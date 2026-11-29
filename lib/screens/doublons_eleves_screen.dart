// ============================================================================
// ÉCRAN « ÉLÈVES EN DOUBLE »
// Liste les paires repérées (voir services/doublons_eleves.dart). Pour
// chaque paire : fusionner les deux fiches (rien n'est perdu : paiements
// regroupés, fiche retirée archivée) ou dire « ce n'est pas un doublon ».
// ============================================================================
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../frais_scolaires.dart';
import '../models.dart';
import '../services/doublons_eleves.dart';

class DoublonsElevesScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const DoublonsElevesScreen({super.key, required this.fraisScolaires});

  @override
  State<DoublonsElevesScreen> createState() => _DoublonsElevesScreenState();
}

class _DoublonsElevesScreenState extends State<DoublonsElevesScreen> {
  bool _chargement = true;
  bool _travail = false;
  List<PaireDoublon> _paires = [];
  List<Map<String, dynamic>> _journal = [];
  Set<String> _ignorees = {};

  FraisScolaires get fs => widget.fraisScolaires;

  String get _cleIgnorees =>
      'doublons_eleves_ignores_${fs.schoolCode ?? 'local'}';

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() => _chargement = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      _ignorees = (prefs.getStringList(_cleIgnorees) ?? const []).toSet();
    } catch (_) {
      _ignorees = {};
    }
    _journal = await fs.lireJournalSync(max: 5000);
    _recalculer();
    if (mounted) setState(() => _chargement = false);
  }

  void _recalculer() {
    _paires = detecterDoublons(fs.currentData.eleves,
        journal: _journal, ignorees: _ignorees);
  }

  Future<void> _ignorer(PaireDoublon p) async {
    _ignorees.add(p.cle);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_cleIgnorees, _ignorees.toList());
    } catch (_) {}
    setState(_recalculer);
  }

  Future<void> _reafficherIgnorees() async {
    _ignorees.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cleIgnorees);
    } catch (_) {}
    setState(_recalculer);
  }

  String _nomComplet(Eleve e) =>
      '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _classe(Eleve e) => '${e.section} — ${e.classe}';

  double _totalPaye(Eleve e) {
    try {
      return fs.getStudentTotalPaid(e);
    } catch (_) {
      return e.paid.values.fold(0.0, (s, v) => s + v);
    }
  }

  String _montant(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Widget _fiche(Eleve e, {String? badge, Color? couleurBadge}) {
    final total = _totalPaye(e);
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (badge != null)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: (couleurBadge ?? Colors.blue).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(badge,
                    style: TextStyle(
                        fontSize: 11,
                        color: couleurBadge ?? Colors.blue,
                        fontWeight: FontWeight.bold)),
              ),
            Text(_nomComplet(e),
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('ID : ${e.id}'),
            Text(_classe(e)),
            Text(
              e.transactions.isEmpty && total == 0
                  ? 'Aucun paiement'
                  : '${e.transactions.length} paiement(s) — ${_montant(total)}',
              style: TextStyle(
                  color: total > 0 ? Colors.green.shade700 : Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  String? _badge(PaireDoublon p, Eleve e) {
    if (e.id == p.idOrigine) return "ID d'origine (ancien nom)";
    if (e.id == p.idRenomme) return 'Fiche modifiée (nouveau nom)';
    return null;
  }

  Future<void> _fusionner(PaireDoublon p) async {
    // Par défaut : on garde l'ID d'origine (c'est lui que connaissent les
    // parents, les reçus et les autres ordinateurs) et le nom de la fiche
    // modifiée. Sans information : la fiche qui a le plus de paiements.
    Eleve idGarde;
    if (p.idOrigine == p.a.id) {
      idGarde = p.a;
    } else if (p.idOrigine == p.b.id) {
      idGarde = p.b;
    } else {
      idGarde = p.b.transactions.length > p.a.transactions.length ? p.b : p.a;
    }
    Eleve infosGardees = idGarde;
    if (p.idRenomme == p.a.id) infosGardees = p.a;
    if (p.idRenomme == p.b.id) infosGardees = p.b;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final autre = identical(idGarde, p.a) ? p.b : p.a;
          return AlertDialog(
            title: const Text('Fusionner les deux fiches'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Matricule (ID) à garder :',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  RadioGroup<Eleve>(
                    groupValue: idGarde,
                    onChanged: (v) => setD(() => idGarde = v!),
                    child: Column(children: [
                      for (final e in [p.a, p.b])
                        RadioListTile<Eleve>(
                          dense: true,
                          value: e,
                          title: Text(e.id),
                          subtitle: Text(_badge(p, e) ?? _nomComplet(e)),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  const Text('Nom et classe à garder :',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  RadioGroup<Eleve>(
                    groupValue: infosGardees,
                    onChanged: (v) => setD(() => infosGardees = v!),
                    child: Column(children: [
                      for (final e in [p.a, p.b])
                        RadioListTile<Eleve>(
                          dense: true,
                          value: e,
                          title: Text(_nomComplet(e)),
                          subtitle: Text(_classe(e)),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "Résultat : une seule fiche, ID ${idGarde.id}, "
                    "${_nomComplet(infosGardees)} (${_classe(infosGardees)}). "
                    "Les paiements des deux fiches sont regroupés. La fiche "
                    "${autre.id} est retirée de la liste et gardée dans "
                    "l'historique des élèves supprimés.",
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Annuler')),
              ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Fusionner')),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;

    final garder = idGarde;
    final retirer = identical(garder, p.a) ? p.b : p.a;
    setState(() => _travail = true);
    final erreur = await fs.fusionnerElevesEnDouble(
      garder: garder,
      retirer: retirer,
      reprendreInfosDeRetire: identical(infosGardees, retirer),
    );
    if (!mounted) return;
    setState(() {
      _travail = false;
      _recalculer();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: erreur == null ? Colors.green : Colors.red,
      duration: const Duration(seconds: 6),
      content: Text(erreur ??
          'Fiches fusionnées (ID ${garder.id}). Pensez à synchroniser pour '
              'envoyer la correction aux autres ordinateurs.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Élèves en double'),
        actions: [
          if (_ignorees.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.visibility),
              tooltip: 'Réafficher les paires marquées « pas un doublon »',
              onPressed: _travail ? null : _reafficherIgnorees,
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Relancer la recherche',
            onPressed: _travail || _chargement ? null : _charger,
          ),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : AbsorbPointer(
              absorbing: _travail,
              child: _paires.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Aucun doublon repéré parmi les '
                          '${fs.currentData.eleves.length} élèves de '
                          "l'année ${fs.currentYear}.",
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '${_paires.length} paire(s) à vérifier '
                            "(année ${fs.currentYear}). Vérifiez chaque "
                            'paire : des frères et sœurs ou des homonymes '
                            'peuvent se ressembler.',
                          ),
                        ),
                        for (final p in _paires)
                          Card(
                            margin: const EdgeInsets.only(bottom: 12),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Icon(
                                      p.signaleParSynchro
                                          ? Icons.sync_problem
                                          : Icons.content_copy,
                                      color: p.signaleParSynchro
                                          ? Colors.orange
                                          : Colors.blueGrey,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(child: Text(p.raison)),
                                  ]),
                                  const SizedBox(height: 10),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _fiche(p.a,
                                          badge: _badge(p, p.a),
                                          couleurBadge: Colors.blue),
                                      const SizedBox(width: 8),
                                      _fiche(p.b,
                                          badge: _badge(p, p.b),
                                          couleurBadge: Colors.deepOrange),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    alignment: WrapAlignment.end,
                                    spacing: 8,
                                    children: [
                                      TextButton(
                                        onPressed: () => _ignorer(p),
                                        child: const Text('Pas un doublon'),
                                      ),
                                      ElevatedButton.icon(
                                        icon: const Icon(Icons.merge_type),
                                        label: const Text('Fusionner…'),
                                        onPressed: () => _fusionner(p),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
    );
  }
}
