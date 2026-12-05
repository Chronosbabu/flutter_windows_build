// ============================================================================
// ÉCRAN « ÉLÈVES EN DOUBLE »
// Liste les groupes de fiches qui semblent être le même élève (plusieurs
// matricules, ou le même matricule répété — voir services/doublons_eleves.dart).
// Pour chaque groupe : « Gérer… » ouvre l'écran où l'on choisit les fiches et
// les paiements qui RESTENT (le reste est supprimé, avec une copie gardée
// dans « Doublons supprimés »), ou « Pas un doublon ».
// ============================================================================
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../frais_scolaires.dart';
import '../models.dart';
import '../services/doublons_eleves.dart';
import 'doublons_supprimes_screen.dart';
import 'gerer_doublon_screen.dart';

class DoublonsElevesScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const DoublonsElevesScreen({super.key, required this.fraisScolaires});

  @override
  State<DoublonsElevesScreen> createState() => _DoublonsElevesScreenState();
}

class _DoublonsElevesScreenState extends State<DoublonsElevesScreen> {
  bool _chargement = true;
  List<GroupeDoublon> _groupes = [];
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
    _groupes = detecterGroupesDoublons(fs.currentData.eleves,
        journal: _journal, ignorees: _ignorees);
  }

  Future<void> _ignorer(GroupeDoublon g) async {
    _ignorees.add(g.cle);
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

  Future<void> _gerer(GroupeDoublon g) async {
    final fait = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => GererDoublonScreen(fraisScolaires: fs, groupe: g),
      ),
    );
    if (!mounted) return;
    setState(_recalculer);
    if (fait == true) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        backgroundColor: Colors.green,
        duration: Duration(seconds: 6),
        content: Text('Doublon nettoyé. Une copie est gardée dans « Doublons '
            'supprimés ». Pensez à synchroniser pour envoyer la correction '
            'aux autres ordinateurs.'),
      ));
    }
  }

  void _ouvrirHistorique() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DoublonsSupprimesScreen(fraisScolaires: fs),
      ),
    );
  }

  String _nomComplet(Eleve e) =>
      '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _montant(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Widget _ligneFiche(Eleve e, Map<String, int> repetitions) {
    final total = fs.getStudentTotalPaid(e);
    final repete = (repetitions[e.id] ?? 0) > 1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.badge_outlined,
              size: 18, color: repete ? Colors.red : Colors.blueGrey),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: '${e.id}  ',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: repete ? Colors.red : null)),
              TextSpan(text: '${_nomComplet(e)} — ${e.classe}  '),
              TextSpan(
                text: e.transactions.isEmpty && total == 0
                    ? 'aucun paiement'
                    : '${e.transactions.length} paiement(s), '
                        '${_montant(total)} FC',
                style: TextStyle(
                    color: total > 0 ? Colors.green.shade700 : Colors.grey),
              ),
            ])),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Élèves en double'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Doublons supprimés',
            onPressed: _ouvrirHistorique,
          ),
          if (_ignorees.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.visibility),
              tooltip: 'Réafficher les groupes marqués « pas un doublon »',
              onPressed: _reafficherIgnorees,
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Relancer la recherche',
            onPressed: _chargement ? null : _charger,
          ),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _groupes.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Aucun doublon repéré parmi les '
                          '${fs.currentData.eleves.length} élèves de '
                          "l'année ${fs.currentYear}.",
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        TextButton.icon(
                          icon: const Icon(Icons.history),
                          label: const Text('Voir les doublons supprimés'),
                          onPressed: _ouvrirHistorique,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '${_groupes.length} élève(s) en double '
                        "(année ${fs.currentYear}). Touchez « Gérer » pour "
                        'choisir les matricules et les paiements qui restent. '
                        'Attention : des frères et sœurs ou des homonymes '
                        'peuvent se ressembler.',
                      ),
                    ),
                    for (final g in _groupes) _carteGroupe(g),
                  ],
                ),
    );
  }

  Widget _carteGroupe(GroupeDoublon g) {
    final repetitions = <String, int>{};
    for (final e in g.fiches) {
      repetitions[e.id] = (repetitions[e.id] ?? 0) + 1;
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () => _gerer(g),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(
                  g.signaleParSynchro ? Icons.sync_problem : Icons.content_copy,
                  color: g.signaleParSynchro ? Colors.orange : Colors.blueGrey,
                  size: 20,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${_nomComplet(g.fiches.first)} — ${g.fiches.length} '
                    'fiches, ${g.nbMatricules} matricule(s)',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ]),
              const SizedBox(height: 4),
              for (final r in g.raisons)
                Text('• $r',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
              const Divider(),
              for (final e in g.fiches) _ligneFiche(e, repetitions),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => _ignorer(g),
                    child: const Text('Pas un doublon'),
                  ),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.checklist),
                    label: const Text('Gérer…'),
                    onPressed: () => _gerer(g),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
