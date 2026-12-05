// ============================================================================
// GÉRER UN ÉLÈVE EN DOUBLE
// L'utilisateur coche UNIQUEMENT ce qui doit rester :
//  1. les fiches (matricules) à garder ;
//  2. les paiements à garder (et la fiche qui les reçoit).
// Tout ce qui n'est pas coché est supprimé de la liste. Une copie complète
// est gardée dans « Doublons supprimés » (consultable plus tard).
// ============================================================================
import 'package:flutter/material.dart';

import '../frais_scolaires.dart';
import '../models.dart';
import '../services/doublons_eleves.dart';

class GererDoublonScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  final GroupeDoublon groupe;
  const GererDoublonScreen(
      {super.key, required this.fraisScolaires, required this.groupe});

  @override
  State<GererDoublonScreen> createState() => _GererDoublonScreenState();
}

class _GererDoublonScreenState extends State<GererDoublonScreen> {
  late final List<Eleve> _fiches;
  late final List<PaiementDoublon> _paiements;
  final Set<Eleve> _fichesGardees = Set<Eleve>.identity();
  final Set<PaiementDoublon> _paiementsGardes = Set<PaiementDoublon>.identity();
  final Map<PaiementDoublon, Eleve> _destinations =
      Map<PaiementDoublon, Eleve>.identity();
  Eleve? _infosDe;
  bool _travail = false;

  FraisScolaires get fs => widget.fraisScolaires;

  @override
  void initState() {
    super.initState();
    _fiches = List<Eleve>.from(widget.groupe.fiches);
    _paiements = fs.paiementsDuGroupe(_fiches);
  }

  // ---------------------------------------------------------------- outils
  String _nomComplet(Eleve e) =>
      '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _montant(double v) =>
      '${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)} FC';

  int _numero(Eleve e) => _fiches.indexWhere((f) => identical(f, e)) + 1;

  String _etiquette(Eleve e) => 'Fiche ${_numero(e)} — ${e.id}';

  bool _gardee(Eleve e) => _fichesGardees.contains(e);

  List<Eleve> get _gardeesOrdonnees => _fiches.where(_gardee).toList();

  /// Fiche qui recevra le paiement [p] s'il est gardé.
  Eleve? _destination(PaiementDoublon p) {
    final choisie = _destinations[p];
    if (choisie != null && _gardee(choisie)) return choisie;
    if (_gardee(p.fiche)) return p.fiche;
    final g = _gardeesOrdonnees;
    return g.isEmpty ? null : g.first;
  }

  double _totalPaiements(Iterable<PaiementDoublon> l) =>
      l.fold(0.0, (s, p) => s + p.montant);

  /// Nombre de fois où le même paiement (même date, même libellé, même
  /// montant) apparaît dans le groupe.
  late final Map<String, int> _copies = () {
    final m = <String, int>{};
    for (final p in _paiements) {
      m[p.signature] = (m[p.signature] ?? 0) + 1;
    }
    return m;
  }();

  bool get _nomsDifferents {
    final s = _fiches
        .map((e) => '${_nomComplet(e).toLowerCase()}|${e.classe}|${e.section}')
        .toSet();
    return s.length > 1;
  }

  // ------------------------------------------------------------ sélection
  void _toutDeselectionner() {
    setState(() {
      _fichesGardees.clear();
      _paiementsGardes.clear();
      _destinations.clear();
      _infosDe = null;
    });
  }

  /// Proposition : garder la fiche qui a le plus de paiements, et UNE copie
  /// de chaque paiement différent. L'utilisateur peut tout changer.
  void _selectionSuggeree() {
    setState(() {
      _fichesGardees.clear();
      _paiementsGardes.clear();
      _destinations.clear();
      Eleve meilleure = _fiches.first;
      double meilleurTotal = -1;
      for (final f in _fiches) {
        final t = _totalPaiements(_paiements.where((p) => identical(p.fiche, f)));
        if (t > meilleurTotal) {
          meilleure = f;
          meilleurTotal = t;
        }
      }
      _fichesGardees.add(meilleure);
      _infosDe = meilleure;
      final vues = <String>{};
      final idsVus = <String>{};
      // D'abord les paiements de la fiche gardée, puis ceux des autres.
      final ordre = [
        ..._paiements.where((p) => identical(p.fiche, meilleure)),
        ..._paiements.where((p) => !identical(p.fiche, meilleure)),
      ];
      for (final p in ordre) {
        final id = p.idPaiement;
        if (id.isNotEmpty && idsVus.contains('${p.type.name}|$id')) continue;
        if (vues.contains(p.signature)) continue;
        vues.add(p.signature);
        if (id.isNotEmpty) idsVus.add('${p.type.name}|$id');
        _paiementsGardes.add(p);
      }
    });
  }

  // -------------------------------------------------------------- appliquer
  Future<void> _appliquer() async {
    final gardees = _gardeesOrdonnees;
    if (gardees.isEmpty) return;
    final supprimees = _fiches.where((f) => !_gardee(f)).toList();
    final pGardes = _paiements.where(_paiementsGardes.contains).toList();
    final pSupprimes =
        _paiements.where((p) => !_paiementsGardes.contains(p)).toList();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmer le nettoyage'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('RESTE :',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              for (final g in gardees)
                Text('• ${g.id} — ${_nomComplet(_nomFinal(g))}'),
              Text('• ${pGardes.length} paiement(s) : '
                  '${_montant(_totalPaiements(pGardes))}'),
              const SizedBox(height: 10),
              Text('SUPPRIMÉ :',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.red.shade700)),
              if (supprimees.isEmpty) const Text('• aucune fiche'),
              for (final s in supprimees)
                Text('• ${_etiquette(s)} — ${_nomComplet(s)}'),
              Text('• ${pSupprimes.length} paiement(s) : '
                  '${_montant(_totalPaiements(pSupprimes))}'),
              const SizedBox(height: 10),
              const Text(
                "Une copie de tout ce qui est supprimé est gardée dans "
                "« Doublons supprimés ».",
                style: TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer le reste'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _travail = true);
    final choix = Map<PaiementDoublon, Eleve>.identity();
    for (final p in pGardes) {
      choix[p] = _destination(p)!;
    }
    final erreur = await fs.nettoyerGroupeDoublon(
      fiches: _fiches,
      gardees: Set<Eleve>.identity()..addAll(gardees),
      paiementsGardes: choix,
      infosDe: gardees.length == 1 ? (_infosDe ?? gardees.first) : null,
    );
    if (!mounted) return;
    setState(() => _travail = false);
    if (erreur != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 6),
        content: Text(erreur),
      ));
      return;
    }
    Navigator.pop(context, true);
  }

  /// Fiche dont le nom et la classe seront gardés pour [g].
  Eleve _nomFinal(Eleve g) {
    if (_gardeesOrdonnees.length == 1 && _infosDe != null) return _infosDe!;
    return g;
  }

  // ------------------------------------------------------------- affichage
  Widget _titreSection(String t, String aide) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            Text(aide,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          ],
        ),
      );

  Widget _caseFiche(Eleve f) {
    final mesPaiements = _paiements.where((p) => identical(p.fiche, f));
    final nbMemeId = _fiches.where((x) => x.id == f.id).length;
    return Card(
      color: _gardee(f) ? Colors.green.shade50 : null,
      margin: const EdgeInsets.only(bottom: 6),
      child: CheckboxListTile(
        value: _gardee(f),
        onChanged: _travail
            ? null
            : (v) => setState(() {
                  if (v == true) {
                    _fichesGardees.add(f);
                  } else {
                    _fichesGardees.remove(f);
                    if (identical(_infosDe, f)) _infosDe = null;
                  }
                  if (_gardeesOrdonnees.length == 1) {
                    _infosDe ??= _gardeesOrdonnees.first;
                  }
                }),
        title: Text('${_etiquette(f)}   ${_nomComplet(f)}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          '${f.section} — ${f.classe}\n'
          '${mesPaiements.length} paiement(s) : '
          '${_montant(_totalPaiements(mesPaiements))}'
          '${nbMemeId > 1 ? '\n⚠ Ce matricule apparaît $nbMemeId fois' : ''}',
        ),
        secondary: Icon(
          _gardee(f) ? Icons.check_circle : Icons.delete_outline,
          color: _gardee(f) ? Colors.green : Colors.red.shade300,
        ),
      ),
    );
  }

  Widget _choixNomClasse() {
    final gardees = _gardeesOrdonnees;
    if (gardees.length != 1 || !_nomsDifferents) return const SizedBox();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _titreSection('Nom et classe à garder',
            'La fiche ${gardees.first.id} prendra le nom et la classe choisis.'),
        RadioGroup<Eleve>(
          groupValue: _infosDe ?? gardees.first,
          onChanged: (v) {
            if (!_travail) setState(() => _infosDe = v);
          },
          child: Column(children: [
            for (final f in _fiches)
              RadioListTile<Eleve>(
                dense: true,
                value: f,
                title: Text(_nomComplet(f)),
                subtitle: Text('${f.section} — ${f.classe}  (${_etiquette(f)})'),
              ),
          ]),
        ),
      ],
    );
  }

  Widget _casePaiement(PaiementDoublon p) {
    final garde = _paiementsGardes.contains(p);
    final nbCopies = _copies[p.signature] ?? 1;
    final dest = _destination(p);
    final gardees = _gardeesOrdonnees;
    final bool vaChanger = garde && dest != null && !identical(dest, p.fiche);
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: garde ? Colors.green.shade50 : Colors.red.shade50,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            dense: true,
            value: garde,
            onChanged: _travail
                ? null
                : (v) => setState(() {
                      if (v == true) {
                        _paiementsGardes.add(p);
                      } else {
                        _paiementsGardes.remove(p);
                      }
                    }),
            title: Text('${p.libelle} — ${_montant(p.montant)}'),
            subtitle: Text([
              if (p.date.isNotEmpty) 'Payé le ${p.date}',
              if (p.idPaiement.isNotEmpty) 'Réf. ${p.idPaiement}',
              if (nbCopies > 1) '⚠ $nbCopies copies identiques dans ce groupe',
              if (!garde) 'Sera supprimé',
            ].join('  ·  ')),
          ),
          if (garde && gardees.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                const Text('Va sur : '),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButton<Eleve>(
                    isExpanded: true,
                    value: dest,
                    items: [
                      for (final g in gardees)
                        DropdownMenuItem(
                            value: g, child: Text(_etiquette(g))),
                    ],
                    onChanged: _travail
                        ? null
                        : (v) => setState(() => _destinations[p] = v!),
                  ),
                ),
              ]),
            )
          else if (vaChanger)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('→ ira sur ${_etiquette(dest)}',
                  style: TextStyle(
                      fontSize: 12, color: Colors.green.shade800)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gardees = _gardeesOrdonnees;
    final pGardes = _paiements.where(_paiementsGardes.contains);
    final pSupprimes = _paiements.where((p) => !_paiementsGardes.contains(p));
    final nbFichesSupprimees = _fiches.length - gardees.length;

    return Scaffold(
      appBar: AppBar(
        title: Text('Gérer : ${_nomComplet(_fiches.first)}'),
      ),
      body: AbsorbPointer(
        absorbing: _travail,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Cochez UNIQUEMENT ce qui doit rester : les fiches '
                '(matricules) et les paiements. Tout ce qui n\'est pas coché '
                'sera supprimé de la liste. Une copie complète est gardée '
                'dans « Doublons supprimés ».',
              ),
            ),
            for (final r in widget.groupe.raisons)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('• $r',
                    style:
                        TextStyle(fontSize: 12, color: Colors.grey.shade700)),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Sélection suggérée'),
                  onPressed: _travail ? null : _selectionSuggeree,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.clear_all),
                  label: const Text('Tout décocher'),
                  onPressed: _travail ? null : _toutDeselectionner,
                ),
              ],
            ),
            _titreSection('1. Fiches (matricules) à garder',
                'Cochez la ou les fiches qui restent. Les autres seront supprimées.'),
            for (final f in _fiches) _caseFiche(f),
            _choixNomClasse(),
            _titreSection('2. Paiements à garder',
                'Cochez les paiements qui restent. Les paiements gardés d\'une '
                    'fiche supprimée passent sur la fiche gardée.'),
            if (_paiements.isEmpty)
              const Text('Aucun paiement sur ces fiches.'),
            for (final f in _fiches)
              if (_paiements.any((p) => identical(p.fiche, f))) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    '${_etiquette(f)} — ${_nomComplet(f)}'
                    '${_gardee(f) ? '' : '  (fiche supprimée)'}',
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _gardee(f) ? null : Colors.red.shade700),
                  ),
                ),
                for (final p in _paiements.where((p) => identical(p.fiche, f)))
                  _casePaiement(p),
              ],
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            boxShadow: const [
              BoxShadow(blurRadius: 4, color: Colors.black26),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  gardees.isEmpty
                      ? 'Cochez au moins une fiche à garder.'
                      : 'Reste : ${gardees.length} fiche(s), '
                          '${pGardes.length} paiement(s) '
                          '(${_montant(_totalPaiements(pGardes))})\n'
                          'Supprimé : $nbFichesSupprimees fiche(s), '
                          '${pSupprimes.length} paiement(s) '
                          '(${_montant(_totalPaiements(pSupprimes))})',
                  style: TextStyle(
                      fontSize: 13,
                      color: gardees.isEmpty ? Colors.red : null),
                ),
              ),
              const SizedBox(width: 8),
              _travail
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : ElevatedButton.icon(
                      icon: const Icon(Icons.cleaning_services),
                      label: const Text('Appliquer'),
                      onPressed: gardees.isEmpty ? null : _appliquer,
                    ),
            ],
          ),
        ),
      ),
    );
  }
}
