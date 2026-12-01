import 'package:flutter/material.dart';
import '../frais_scolaires.dart';
import '../models.dart';

// ============================================================================
// PAIEMENTS « AUTRES FRAIS » SANS ÉLÈVE
// ----------------------------------------------------------------------------
// Un paiement « autres frais » est relié à l'élève par son ID. Quand plus
// aucune fiche ne porte cet ID (élève supprimé définitivement, corbeille
// vidée, fiche reçue d'un autre ordinateur puis supprimée…), le paiement
// reste compté dans les totaux mais les rapports affichent
// « Élève introuvable ». Cet écran permet de :
//   • voir ces paiements (avec le nom retrouvé quand c'est possible) ;
//   • les RATTACHER au bon élève (ex. élève réinscrit avec un nouvel ID) ;
//   • les ANNULER s'ils ne correspondent à aucun argent réel.
// ============================================================================

class PaiementsSansEleveScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const PaiementsSansEleveScreen({super.key, required this.fraisScolaires});

  @override
  State<PaiementsSansEleveScreen> createState() =>
      _PaiementsSansEleveScreenState();
}

class _PaiementsSansEleveScreenState extends State<PaiementsSansEleveScreen> {
  FraisScolaires get fs => widget.fraisScolaires;
  bool _busy = false;

  String _fc(double v) => '${v.toStringAsFixed(0)} FC';

  String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _nomEleve(Eleve e) =>
      '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  void _snack(String msg, {Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), backgroundColor: color));
  }

  /// Nom connu pour un groupe de paiements (même ID d'élève).
  String _nomConnu(List<AutreFraisPaiement> ps) {
    for (final p in ps) {
      if (p.eleveNom.trim().isNotEmpty) return p.eleveNom.trim();
    }
    return fs.nomConnuPourEleveId(ps.first.eleveId);
  }

  /// Élèves actuels portant exactement le même nom complet.
  List<Eleve> _memesNoms(String nom) {
    if (nom.trim().isEmpty) return const [];
    final n = _norm(nom);
    return fs.currentData.eleves.where((e) => _norm(_nomEleve(e)) == n).toList();
  }

  // --------------------------------------------------------------------------
  // CHOIX D'UN ÉLÈVE
  // --------------------------------------------------------------------------
  Future<Eleve?> _choisirEleve(String nomConnu) async {
    final ctrl = TextEditingController(text: nomConnu);
    final eleves = List<Eleve>.from(fs.currentData.eleves)
      ..sort((a, b) => _nomEleve(a).compareTo(_nomEleve(b)));
    final Eleve? choisi = await showDialog<Eleve>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final mots = _norm(ctrl.text)
              .split(' ')
              .where((m) => m.isNotEmpty)
              .toList();
          final filtres = eleves.where((e) {
            if (mots.isEmpty) return true;
            final t = _norm('${_nomEleve(e)} ${e.id} ${e.classe}');
            return mots.every(t.contains);
          }).take(60).toList();
          return AlertDialog(
            title: const Text('Rattacher à quel élève ?'),
            content: SizedBox(
              width: 460,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Rechercher (nom, ID, classe)',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setD(() {}),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtres.isEmpty
                        ? const Center(child: Text('Aucun élève trouvé.'))
                        : ListView.separated(
                      itemCount: filtres.length,
                      separatorBuilder: (_, _) =>
                      const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final e = filtres[i];
                        return ListTile(
                          dense: true,
                          title: Text(_nomEleve(e)),
                          subtitle:
                          Text('ID ${e.id} • ${e.classe} • ${e.section}'),
                          onTap: () => Navigator.pop(ctx, e),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler'),
              ),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    return choisi;
  }

  Future<bool> _confirmer(String titre, String message, String bouton,
      Color couleur) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titre),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Retour'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: couleur, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(bouton),
          ),
        ],
      ),
    );
    return r == true;
  }

  // --------------------------------------------------------------------------
  // ACTIONS
  // --------------------------------------------------------------------------
  Future<void> _rattacher(List<AutreFraisPaiement> ps, String nomConnu,
      {Eleve? eleve}) async {
    final Eleve? cible = eleve ?? await _choisirEleve(nomConnu);
    if (cible == null) return;
    final double total = ps.fold(0.0, (s, p) => s + p.montant);
    final ok = await _confirmer(
      'Rattacher ${ps.length} paiement(s) ?',
      '${ps.length} paiement(s) — ${_fc(total)}\n'
          'seront rattachés à :\n${_nomEleve(cible)} '
          '(ID ${cible.id}, ${cible.classe}).\n\n'
          'Ils apparaîtront ensuite sous son nom dans les rapports. '
          'L\'opération est notée dans le journal.',
      'Rattacher',
      Colors.indigo,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      for (final p in ps) {
        await fs.rattacherPaiementAutreFrais(paiement: p, eleve: cible);
      }
      _snack('✅ ${ps.length} paiement(s) rattaché(s) à ${_nomEleve(cible)}.',
          color: Colors.green);
    } catch (e) {
      _snack('❌ Rattachement impossible : $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _annuler(List<AutreFraisPaiement> ps, String nomConnu) async {
    final double total = ps.fold(0.0, (s, p) => s + p.montant);
    final ok = await _confirmer(
      'Annuler ${ps.length} paiement(s) ?',
      '${ps.length} paiement(s) — ${_fc(total)}\n'
          '${nomConnu.isNotEmpty ? 'Élève : $nomConnu' : 'Élève introuvable'}'
          '\n\nÀ faire SEULEMENT si cet argent n\'a jamais été reçu (erreur, '
          'élève d\'essai…). Les paiements seront retirés des totaux et des '
          'rapports, sur cet ordinateur et les autres après '
          'synchronisation. L\'annulation est notée dans le journal.',
      'Annuler les paiements',
      Colors.red,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      for (final p in ps) {
        await fs.annulerPaiementAutreFraisSansEleve(paiement: p);
      }
      _snack('✅ ${ps.length} paiement(s) annulé(s) (${_fc(total)}).',
          color: Colors.orange);
    } catch (e) {
      _snack('❌ Annulation impossible : $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // --------------------------------------------------------------------------
  // AFFICHAGE
  // --------------------------------------------------------------------------
  Widget _carteGroupe(String eleveId, List<AutreFraisPaiement> ps) {
    final String nomConnu = _nomConnu(ps);
    final double total = ps.fold(0.0, (s, p) => s + p.montant);
    final memes = _memesNoms(nomConnu);
    final String classe = ps
        .map((p) => p.eleveClasse)
        .firstWhere((c) => c.trim().isNotEmpty, orElse: () => '');

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.orange.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.person_off, color: Colors.orange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    nomConnu.isNotEmpty
                        ? '$nomConnu (fiche supprimée)'
                        : 'Élève introuvable (nom inconnu)',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
                Text(_fc(total),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.red)),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 2),
              child: Text(
                'Ancien ID : ${eleveId.isEmpty ? '(vide)' : eleveId}'
                    '${classe.isNotEmpty ? ' • Classe au moment du paiement : $classe' : ''}',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
            const Divider(),
            ...ps.map((p) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p.autreFraisNom}'
                          '${p.trancheLibelle.isNotEmpty ? ' — ${p.trancheLibelle}' : ''}'
                          '\n${p.dateFormatee} • par ${p.enregistrePar}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                  Text(_fc(p.montant),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            )),
            if (memes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Un élève actuel porte le même nom (probablement '
                          'réinscrit avec un nouvel ID) :',
                      style: TextStyle(fontSize: 12),
                    ),
                    ...memes.map((e) => TextButton.icon(
                      icon: const Icon(Icons.link, size: 18),
                      label: Text(
                          'Rattacher à ${_nomEleve(e)} (ID ${e.id}, ${e.classe})'),
                      onPressed: _busy
                          ? null
                          : () => _rattacher(ps, nomConnu, eleve: e),
                    )),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.link),
                  label: const Text('Rattacher à un élève…'),
                  onPressed: _busy ? null : () => _rattacher(ps, nomConnu),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.block, color: Colors.red),
                  label: const Text('Annuler ces paiements',
                      style: TextStyle(color: Colors.red)),
                  style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.red)),
                  onPressed: _busy ? null : () => _annuler(ps, nomConnu),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sansEleve = fs.paiementsAutresFraisSansEleve();
    final Map<String, List<AutreFraisPaiement>> parEleve = {};
    for (final p in sansEleve) {
      parEleve.putIfAbsent(p.eleveId, () => []).add(p);
    }
    final double total = sansEleve.fold(0.0, (s, p) => s + p.montant);

    return Scaffold(
      appBar: AppBar(title: const Text('Paiements sans élève')),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: Colors.orange.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    sansEleve.isEmpty
                        ? '✅ Tous les paiements des autres frais de '
                        '${fs.currentYear} sont reliés à un élève présent '
                        'dans la machine.'
                        : '${sansEleve.length} paiement(s) — ${_fc(total)} — '
                        'pour ${parEleve.length} élève(s) dont la fiche '
                        'n\'existe plus dans la machine (supprimée '
                        'définitivement, corbeille vidée, ou supprimée '
                        'sur un autre ordinateur). Ces montants sont '
                        'comptés dans les totaux et les rapports.\n\n'
                        '• Si l\'élève est toujours là sous un autre ID '
                        '(réinscrit) : « Rattacher ».\n'
                        '• Si cet argent n\'a jamais été reçu : « Annuler ».\n'
                        '• Si l\'argent a bien été reçu d\'un élève parti : '
                        'ne touchez à rien, son nom s\'affiche désormais '
                        'dans les rapports quand il est connu.',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...parEleve.entries.map((e) => _carteGroupe(e.key, e.value)),
            ],
          ),
          if (_busy)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x33000000),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
        ],
      ),
    );
  }
}
