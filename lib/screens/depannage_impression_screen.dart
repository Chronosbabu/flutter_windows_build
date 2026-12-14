import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../frais_scolaires.dart';
import '../services/depannage_impression.dart';

/// Écran « Dépannage de l'impression » (ouvert depuis « Mise en forme des
/// reçus ») : cause du blocage, reçus en attente, et bouton
/// « RELANCER LES IMPRESSIONS » qui fait uniquement des réparations sûres.
class DepannageImpressionScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const DepannageImpressionScreen({super.key, required this.fraisScolaires});

  @override
  State<DepannageImpressionScreen> createState() =>
      _DepannageImpressionScreenState();
}

class _DepannageImpressionScreenState extends State<DepannageImpressionScreen> {
  String _imprimante = '';
  EtatImpression? _etat;
  Diagnostic? _diag;
  bool _occupe = false;
  String _etape = '';
  List<Map<String, dynamic>> _historique = [];

  /// Intervalle entre deux lectures pour savoir si la file avance.
  static const Duration _intervalle = Duration(seconds: 8);

  @override
  void initState() {
    super.initState();
    _actualiser();
  }

  String _h(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'
          ':${d.second.toString().padLeft(2, '0')}';

  Future<void> _chargerHistorique() async {
    final h = await DepannageImpression.historique();
    if (mounted) setState(() => _historique = h);
  }

  /// Deux lectures espacées → diagnostic fiable (la file avance-t-elle ?).
  Future<Diagnostic?> _analyser() async {
    final prefs = await SharedPreferences.getInstance();
    _imprimante = prefs.getString('printer_name') ?? '';
    if (_imprimante.isEmpty) {
      final d = const Diagnostic(
        action: ActionReparation.choisirImprimante,
        bloque: true,
        cause: 'Aucune imprimante de reçus n\'est choisie dans EduPay.',
        conseil: 'Choisissez-la dans les Paramètres.',
      );
      if (mounted) setState(() => _diag = d);
      return d;
    }
    _etapeTexte('Lecture de l\'état de l\'imprimante…');
    final a = await DepannageImpression.lireEtat(_imprimante);
    if (mounted) setState(() => _etat = a);
    EtatImpression b = a;
    if (a.lectureOk && a.spouleurActif && a.enAttente.isNotEmpty) {
      _etapeTexte('Vérification que les reçus avancent (8 secondes)…');
      await Future.delayed(_intervalle);
      b = await DepannageImpression.lireEtat(_imprimante);
    }
    final d = diagnostiquer(a, b);
    if (mounted) {
      setState(() {
        _etat = b;
        _diag = d;
      });
    }
    return d;
  }

  void _etapeTexte(String t) {
    if (mounted) setState(() => _etape = t);
  }

  Future<void> _actualiser() async {
    if (_occupe) return;
    setState(() => _occupe = true);
    try {
      await _analyser();
      await _chargerHistorique();
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<bool> _confirmer(String titre, String texte,
      {String bouton = 'Continuer'}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titre),
        content: SingleChildScrollView(child: Text(texte)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Annuler')),
          ElevatedButton(
              onPressed: () => Navigator.pop(c, true), child: Text(bouton)),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _info(String titre, String texte, {bool ok = true}) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Row(children: [
          Icon(ok ? Icons.check_circle : Icons.warning_amber,
              color: ok ? Colors.green : Colors.orange),
          const SizedBox(width: 8),
          Expanded(child: Text(titre)),
        ]),
        content: SingleChildScrollView(child: Text(texte)),
        actions: [
          ElevatedButton(
              onPressed: () => Navigator.pop(c), child: const Text('OK')),
        ],
      ),
    );
  }

  String _texteTravail(TravailImpression t) {
    final h = t.soumis == null ? '' : ' (envoyé à ${_h(t.soumis!.toLocal())})';
    return '« ${t.nomLisible} »$h';
  }

  // --------------------------------------------------------------------------
  // BOUTON PRINCIPAL
  // --------------------------------------------------------------------------

  Future<void> _relancer() async {
    if (_occupe) return;
    setState(() => _occupe = true);
    try {
      final d = await _analyser();
      if (d == null || !mounted) return;
      await _appliquer(d);
      await _chargerHistorique();
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _appliquer(Diagnostic d) async {
    final etatAvant = _etat;
    final t = d.travail;
    switch (d.action) {
      case ActionReparation.aucune:
      case ActionReparation.patienter:
        await _proposerFileEduPay(d);
        return;
      case ActionReparation.verifierImprimante:
      case ActionReparation.choisirImprimante:
        await _info('À faire sur l\'imprimante', '${d.cause}\n\n${d.conseil}',
            ok: false);
        return;

      case ActionReparation.reprendreTravail:
        if (t == null) return;
        _etapeTexte('Remise en route du reçu…');
        final r = await DepannageImpression.reprendreTravail(_imprimante, t);
        await _apresAction(d, 'Reprise du reçu', r, etatAvant);
        return;

      case ActionReparation.annulerTravail:
        if (t == null) return;
        final ok = await _confirmer(
          'Retirer le reçu bloqué ?',
          '${d.cause}\n\nReçu concerné : ${_texteTravail(t)}\n\n'
              'Seul ce reçu sera retiré de la file Windows. Les '
              '${d.nbEnAttente - 1} autre(s) reçu(s) restent et repartent.\n\n'
              'Ce reçu ne sera PAS réimprimé automatiquement : vérifiez le '
              'papier et, s\'il n\'est pas sorti en entier, réimprimez-le '
              'depuis la fiche de l\'élève (duplicata).',
          bouton: 'Retirer ce reçu',
        );
        if (!ok) return;
        _etapeTexte('Retrait du reçu bloqué…');
        final r = await DepannageImpression.annulerTravail(_imprimante, t);
        if (!r.ok) {
          // Reçu impossible à retirer avec les droits actuels → proposer le
          // redémarrage du service (administrateur) en ne retirant que lui.
          await DepannageImpression.noterIncident(
              imprimante: _imprimante,
              cause: d.cause,
              action: 'Retrait du reçu',
              resultat: 'Échec : ${r.message}',
              travail: t);
          await _proposerRedemarrage(d,
              raison: 'Windows refuse de retirer ce reçu (${r.message}).');
          return;
        }
        // Vérifier qu'il a vraiment quitté la file (sinon : coincé en
        // « suppression » → redémarrage nécessaire).
        _etapeTexte('Vérification…');
        await Future.delayed(const Duration(seconds: 4));
        final e = await DepannageImpression.lireEtat(_imprimante);
        final encore = e.enAttente.any((x) => x.id == t.id);
        if (encore) {
          await DepannageImpression.noterIncident(
              imprimante: _imprimante,
              cause: d.cause,
              action: 'Retrait du reçu',
              resultat: 'Toujours présent (coincé en suppression)',
              travail: t);
          await _proposerRedemarrage(d,
              raison: 'Le reçu est resté coincé « en suppression ».');
          return;
        }
        await _apresAction(d, 'Retrait du reçu bloqué', r, etatAvant);
        return;

      case ActionReparation.redemarrerSpouleur:
        await _proposerRedemarrage(d);
        return;

      case ActionReparation.demarrerSpouleur:
        if (!await _confirmer(
            'Redémarrer le service d\'impression ?',
            '${d.cause}\n\nWindows va demander l\'autorisation '
                '(« Voulez-vous autoriser… ? ») : répondez Oui.\n'
                'Aucun reçu n\'est supprimé.',
            bouton: 'Redémarrer')) {
          return;
        }
        _etapeTexte('Redémarrage du service d\'impression…');
        final r = await DepannageImpression.redemarrerSpouleur(_imprimante);
        await _apresAction(d, 'Démarrage du service d\'impression', r,
            etatAvant);
        return;

      case ActionReparation.reprendreImprimante:
        if (!await _confirmer(
            'Remettre l\'imprimante en marche ?',
            '${d.cause}\n\nWindows va demander l\'autorisation : répondez '
                'Oui. Aucun reçu n\'est supprimé.',
            bouton: 'Remettre en marche')) {
          return;
        }
        _etapeTexte('Remise en marche de l\'imprimante…');
        final r = await DepannageImpression.reprendreImprimante(_imprimante);
        await _apresAction(d, 'Remise en marche de l\'imprimante', r,
            etatAvant);
        return;
    }
  }

  Future<void> _proposerRedemarrage(Diagnostic d, {String? raison}) async {
    final t = d.travail;
    final autres = _etat?.travauxAutres ?? 0;
    final ok = await _confirmer(
      'Redémarrer le service d\'impression ?',
      '${raison ?? d.cause}\n\n'
          '${t != null ? 'Seul le reçu ${_texteTravail(t)} sera retiré. ' : ''}'
          'Tous les autres reçus sont gardés et repartent après le '
          'redémarrage.'
          '${autres > 0 ? '\nLes $autres document(s) des autres imprimantes '
          '(HP…) sont aussi gardés : ils sont seulement mis en attente '
          'quelques secondes.' : ''}\n\n'
          'Windows va demander l\'autorisation (« Voulez-vous autoriser… ? ») '
          ': répondez Oui.',
      bouton: 'Redémarrer',
    );
    if (!ok) return;
    _etapeTexte('Redémarrage du service d\'impression (jusqu\'à 1 minute)…');
    final etatAvant = _etat;
    final r =
    await DepannageImpression.redemarrerSpouleur(_imprimante, retirer: t);
    await _apresAction(d, 'Redémarrage du service d\'impression', r, etatAvant);
  }

  /// Après une réparation : on observe la file pour dire honnêtement ce
  /// qui s'est passé (« transmis à l'imprimante », jamais « imprimé »).
  Future<void> _apresAction(Diagnostic d, String action, ResultatAction r,
      EtatImpression? etatAvant) async {
    if (!r.ok) {
      await DepannageImpression.noterIncident(
          imprimante: _imprimante,
          cause: d.cause,
          action: action,
          resultat: 'Échec : ${r.message}',
          travail: d.travail);
      await _info('La réparation n\'a pas abouti', r.message, ok: false);
      return;
    }
    _etapeTexte('Observation de la file (10 secondes)…');
    await Future.delayed(const Duration(seconds: 10));
    final apres = await DepannageImpression.lireEtat(_imprimante);
    final dApres = diagnostiquer(apres, apres);
    final idsApres = apres.enAttente.map((x) => x.id).toSet();
    final partis = (etatAvant?.enAttente ?? const <TravailImpression>[])
        .where((x) => x.id != d.travail?.id && !idsApres.contains(x.id))
        .length;
    if (mounted) {
      setState(() {
        _etat = apres;
        _diag = dApres;
      });
    }
    final reste = apres.enAttente.length;
    final repart = partis > 0 || reste == 0;
    final resume = repart
        ? '$partis reçu(s) transmis à l\'imprimante depuis la réparation, '
        '$reste encore en attente.'
        : 'Aucun reçu n\'est encore reparti ($reste en attente).';
    await DepannageImpression.noterIncident(
        imprimante: _imprimante,
        cause: d.cause,
        action: action,
        resultat: '${r.message} $resume',
        travail: d.travail);
    final retire = d.travail != null &&
        (d.action == ActionReparation.annulerTravail ||
            d.action == ActionReparation.redemarrerSpouleur)
        ? '\n\nReçu retiré : ${_texteTravail(d.travail!)}. Vérifiez le papier ; '
        's\'il manque, réimprimez-le depuis la fiche de l\'élève (duplicata).'
        : '';
    await _info(
      repart ? 'Les impressions repartent' : 'Réparation faite, à vérifier',
      '${r.message}\n\n$resume\n\nVérifiez que les reçus sortent bien sur le '
          'papier.${repart ? '' : '\n\n${dApres.cause}\n${dApres.conseil}'}'
          '$retire',
      ok: repart,
    );
  }

  /// Rien de bloqué dans Windows : proposer d'envoyer les reçus restés dans
  /// la file d'attente d'EduPay (jamais envoyés). Pas de doublon : EduPay
  /// saute les reçus déjà marqués comme imprimés.
  Future<void> _proposerFileEduPay(Diagnostic d) async {
    final n = widget.fraisScolaires.receiptQueue.length;
    if (n == 0 || d.nbEnAttente > 0) {
      await _info(d.action == ActionReparation.patienter
          ? 'Impression en cours'
          : 'Rien de bloqué', '${d.cause}\n\n${d.conseil}'.trim(),
          ok: d.action != ActionReparation.patienter);
      return;
    }
    final ok = await _confirmer(
      'Envoyer les reçus en attente dans EduPay ?',
      '${d.cause}\n\n$n reçu(s) n\'ont jamais pu être envoyés à l\'imprimante '
          'et attendent dans EduPay. Les envoyer maintenant ?',
      bouton: 'Envoyer',
    );
    if (!ok) return;
    _etapeTexte('Envoi des reçus en attente…');
    final envoyes = await widget.fraisScolaires.flushReceiptQueue();
    final reste = widget.fraisScolaires.receiptQueue.length;
    await DepannageImpression.noterIncident(
        imprimante: _imprimante,
        cause: '$n reçu(s) en attente dans EduPay',
        action: 'Envoi de la file EduPay',
        resultat: '$envoyes envoyé(s), $reste restant(s)');
    await _info(
        'Envoi terminé',
        '$envoyes reçu(s) transmis à l\'imprimante, $reste encore en attente.'
            '\nVérifiez qu\'ils sortent bien sur le papier.',
        ok: reste == 0);
  }

  Future<void> _retirerUn(TravailImpression t) async {
    if (_occupe) return;
    final ok = await _confirmer(
      'Retirer ce reçu de la file ?',
      'Reçu : ${_texteTravail(t)}\nÉtat : ${t.statutFr}\n\n'
          'Il ne sera PAS réimprimé automatiquement. S\'il n\'est pas sorti, '
          'réimprimez-le depuis la fiche de l\'élève (duplicata).',
      bouton: 'Retirer',
    );
    if (!ok) return;
    setState(() => _occupe = true);
    try {
      _etapeTexte('Retrait du reçu…');
      final r = await DepannageImpression.annulerTravail(_imprimante, t);
      await DepannageImpression.noterIncident(
          imprimante: _imprimante,
          cause: 'Retrait manuel',
          action: 'Retrait du reçu',
          resultat: r.ok ? r.message : 'Échec : ${r.message}',
          travail: t);
      if (!r.ok) await _info('Impossible de retirer ce reçu', r.message, ok: false);
      await _analyser();
      await _chargerHistorique();
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  // --------------------------------------------------------------------------
  // AFFICHAGE
  // --------------------------------------------------------------------------

  Widget _ligne(String libelle, String valeur, {Color? couleur}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
          width: 230,
          child: Text(libelle,
              style: const TextStyle(color: Colors.black54))),
      Expanded(
          child: Text(valeur,
              style: TextStyle(
                  fontWeight: FontWeight.w600, color: couleur))),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) {
      return Scaffold(
        appBar: AppBar(title: const Text('Dépannage de l\'impression')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Ce dépannage fonctionne sur l\'ordinateur Windows de l\'école, '
                  'là où l\'imprimante des reçus est branchée.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final e = _etat;
    final d = _diag;
    final attente = e?.enAttente ?? const <TravailImpression>[];
    final fileEduPay = widget.fraisScolaires.receiptQueue.length;
    final couleurCause = d == null
        ? Colors.grey
        : (d.bloque
        ? Colors.red
        : (d.action == ActionReparation.patienter
        ? Colors.orange
        : Colors.green));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dépannage de l\'impression'),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            elevation: 3,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('État de l\'impression',
                      style:
                      TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  _ligne('Imprimante des reçus',
                      _imprimante.isEmpty ? '(aucune choisie)' : _imprimante),
                  if (e != null && e.lectureOk) ...[
                    _ligne('État de l\'imprimante', e.etatImprimanteFr,
                        couleur: e.etatImprimanteFr == 'Prête'
                            ? Colors.green
                            : Colors.red),
                    _ligne(
                        'Service d\'impression Windows',
                        e.spouleurActif ? 'En marche' : 'Arrêté',
                        couleur: e.spouleurActif ? Colors.green : Colors.red),
                    _ligne('Reçus en attente dans Windows',
                        '${attente.length}',
                        couleur: attente.isEmpty ? null : Colors.orange),
                    _ligne('Dont en erreur', '${e.nbErreur}',
                        couleur: e.nbErreur > 0 ? Colors.red : null),
                    if (e.nbConserves > 0)
                      _ligne('Déjà transmis (gardés par Windows)',
                          '${e.nbConserves}'),
                  ],
                  _ligne('Reçus pas encore envoyés par EduPay', '$fileEduPay',
                      couleur: fileEduPay > 0 ? Colors.orange : null),
                  if (e != null)
                    _ligne('Dernière vérification', _h(e.lueLe.toLocal())),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (d != null)
            Card(
              color: couleurCause.withValues(alpha: 0.08),
              shape: RoundedRectangleBorder(
                  side: BorderSide(color: couleurCause),
                  borderRadius: BorderRadius.circular(8)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(d.bloque ? Icons.error : Icons.info,
                          color: couleurCause),
                      const SizedBox(width: 8),
                      const Text('Cause',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ]),
                    const SizedBox(height: 6),
                    Text(d.cause, style: const TextStyle(fontSize: 15)),
                    if (d.conseil.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(d.conseil,
                          style: const TextStyle(color: Colors.black87)),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          SizedBox(
            height: 56,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo,
                foregroundColor: Colors.white,
                textStyle:
                const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              onPressed: _occupe ? null : _relancer,
              icon: _occupe
                  ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: Colors.white))
                  : const Icon(Icons.restart_alt),
              label: const Text('RELANCER LES IMPRESSIONS'),
            ),
          ),
          if (_occupe && _etape.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_etape, textAlign: TextAlign.center),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _occupe ? null : _actualiser,
            icon: const Icon(Icons.refresh),
            label: const Text('Actualiser l\'état'),
          ),
          const SizedBox(height: 12),
          Card(
            child: ExpansionTile(
              initiallyExpanded: attente.isNotEmpty && attente.length <= 15,
              leading: const Icon(Icons.queue),
              title: Text('Reçus en attente dans Windows (${attente.length})'),
              children: [
                if (attente.isEmpty)
                  const ListTile(title: Text('Aucun reçu en attente.')),
                for (var i = 0; i < attente.length; i++)
                  ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: attente[i].enErreur
                          ? Colors.red.shade100
                          : Colors.grey.shade200,
                      child: Text('${i + 1}',
                          style: const TextStyle(fontSize: 12)),
                    ),
                    title: Text(attente[i].nomLisible),
                    subtitle: Text(
                        '${attente[i].statutFr}'
                            '${attente[i].soumis == null ? '' : ' — envoyé à ${_h(attente[i].soumis!.toLocal())}'}'
                            ' — n° ${attente[i].id}'),
                    trailing: IconButton(
                      tooltip: 'Retirer ce reçu de la file',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _occupe ? null : () => _retirerUn(attente[i]),
                    ),
                  ),
              ],
            ),
          ),
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.history),
              title: Text('Historique des incidents (${_historique.length})'),
              children: [
                if (_historique.isEmpty)
                  const ListTile(title: Text('Aucun incident enregistré.')),
                for (final h in _historique.take(50))
                  ListTile(
                    dense: true,
                    title: Text('${h['action'] ?? ''} — ${h['resultat'] ?? ''}'),
                    subtitle: Text(
                        '${(h['date'] ?? '').toString().replaceFirst('T', ' ').split('.').first}'
                            '\n${h['cause'] ?? ''}'
                            '${h['recu'] != null ? '\nReçu : ${h['recu']}' : ''}'),
                    isThreeLine: true,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Sécurité : un reçu n\'est jamais réimprimé automatiquement '
                '(pas de doublon). On ne retire qu\'un seul reçu à la fois, '
                'toujours après votre accord, et seulement sur l\'imprimante '
                'des reçus.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ],
      ),
    );
  }
}
