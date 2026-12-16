import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../frais_scolaires.dart';

// ============================================================================
// ⚡ NOUVEAU — ÉCRANS DES CAISSES « AUTRES FRAIS » ET « ARGENT RETENU »
// ----------------------------------------------------------------------------
// Équivalents, pour ces deux caisses, des boutons de la fenêtre Répartition
// du minerval :
//   - MouvementsCaisseScreen (parJour = false) : Preuves de paiement, mois
//     par mois, paiement par paiement ;
//   - MouvementsCaisseScreen (parJour = true) : Journal de caisse, jour par
//     jour ;
//   - RepartitionCaisseSectionsScreen : Autres répartitions (par section) ;
//   - EvolutionCaisseScreen : Courbe d'évolution.
// Lecture seule : aucune donnée n'est modifiée.
// ============================================================================

String _fc(double v) => "${formatMontant(v)} FC";

/// Choix de période commun : aujourd'hui, ce mois, un mois choisi, l'année.
class _ChoixPeriode extends StatelessWidget {
  final FraisScolaires fs;
  final String periode; // 'today' | 'month' | 'mois' | 'year'
  final String mois;
  final ValueChanged<String> onPeriode;
  final ValueChanged<String> onMois;

  const _ChoixPeriode({
    required this.fs,
    required this.periode,
    required this.mois,
    required this.onPeriode,
    required this.onMois,
  });

  @override
  Widget build(BuildContext context) {
    Widget chip(String v, String label) => ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: periode == v,
      selectedColor: Colors.indigo.shade100,
      onSelected: (_) => onPeriode(v),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(spacing: 6, runSpacing: 6, children: [
          chip('today', "Aujourd'hui"),
          chip('month', "Ce mois"),
          chip('mois', "Un mois choisi"),
          chip('year', "Toute l'année"),
        ]),
        if (periode == 'mois') ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('periode_mois_$mois'),
            initialValue: mois,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: "Mois scolaire",
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: fs.months
                .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                .toList(),
            onChanged: (v) {
              if (v != null) onMois(v);
            },
          ),
        ],
      ],
    );
  }
}

String _moisInitial(FraisScolaires fs) {
  final c = fs.currentSchoolMonthName;
  return (c != null && fs.months.contains(c)) ? c : fs.months.first;
}

// ============================================================================
// PREUVES DE PAIEMENT (MOIS PAR MOIS) / JOURNAL (JOUR PAR JOUR)
// ============================================================================
class MouvementsCaisseScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  final String caisse;
  final bool parJour;

  const MouvementsCaisseScreen({
    super.key,
    required this.fraisScolaires,
    required this.caisse,
    required this.parJour,
  });

  @override
  State<MouvementsCaisseScreen> createState() => _MouvementsCaisseScreenState();
}

class _MouvementsCaisseScreenState extends State<MouvementsCaisseScreen> {
  late String _periode;
  late String _mois;
  String? _section;
  String? _classe;
  String? _source;
  bool _generation = false;

  FraisScolaires get fs => widget.fraisScolaires;
  bool get _retenu => widget.caisse == kCaisseRetenue;

  @override
  void initState() {
    super.initState();
    _periode = widget.parJour ? 'month' : 'year';
    _mois = _moisInitial(fs);
  }

  String get _periodeCalc => _periode == 'mois' ? 'month' : _periode;
  String? get _moisCalc => _periode == 'mois' ? _mois : null;

  Future<void> _pdf() async {
    setState(() => _generation = true);
    final String dateJour = DateTime.now().toString().split(' ')[0];
    final String type = widget.parJour ? 'Journal' : 'Preuves';
    final String nomCaisse =
    widget.caisse == kCaisseRetenue ? 'ArgentRetenu' : 'AutresFrais';
    final result = await fs.generateMouvementsCaissePdf(
      filename: "${type}_${nomCaisse}_$dateJour",
      caisse: widget.caisse,
      parJour: widget.parJour,
      period: _periodeCalc,
      mois: _moisCalc,
      section: _section,
      classe: _classe,
      source: _source,
      city: fs.lastReportCity,
    );
    if (!mounted) return;
    setState(() => _generation = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result['success'] == true
          ? "✅ PDF généré : ${result['path']}"
          : "❌ ${result['error'] ?? 'Échec'}"),
      backgroundColor: result['success'] == true ? Colors.green : Colors.red,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tous = fs.mouvementsCaisse(widget.caisse);
    final sections = <String>{for (final m in tous) m.section}
      ..removeWhere((s) => s.isEmpty);
    final listeSections = [
      ...fs.config.sections.where(sections.contains),
      ...(sections.where((s) => !fs.config.sections.contains(s)).toList()
        ..sort()),
    ];
    final classes = (<String>{
      for (final m in tous)
        if (_section == null || m.section == _section) m.classe
    }..removeWhere((c) => c.isEmpty))
        .toList()
      ..sort();
    if (_classe != null && !classes.contains(_classe)) _classe = null;
    final Map<String, String> sources = {
      for (final m in tous) m.source: m.sourceNom,
    };
    if (_source != null && !sources.containsKey(_source)) _source = null;

    final groupes = fs.mouvementsCaisseGroupes(
      widget.caisse,
      parJour: widget.parJour,
      period: _periodeCalc,
      mois: _moisCalc,
      section: _section,
      classe: _classe,
      source: _source,
    );
    double total = 0, totalReel = 0;
    int nb = 0;
    for (final l in groupes.values) {
      for (final m in l) {
        total += m.montant;
        totalReel += m.montantReel;
        nb++;
      }
    }

    final String titre = widget.parJour
        ? "Journal — ${libelleCaisse(widget.caisse)}"
        : "Preuves de paiement — ${libelleCaisse(widget.caisse)}";

    return Scaffold(
      appBar: AppBar(
        title: Text(titre),
        actions: [
          IconButton(
            tooltip: "Générer le PDF",
            onPressed: _generation || groupes.isEmpty ? null : _pdf,
            icon: _generation
                ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.picture_as_pdf),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.indigo.withAlpha(15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              widget.parJour
                  ? "L'argent reçu rangé par JOUR de paiement, versement par "
                  "versement (date et heure du reçu)."
                  : (_retenu
                  ? "L'argent retenu rangé par MOIS : pour le minerval, le "
                  "mois payé ; pour les autres frais, le mois du "
                  "paiement. Chaque ligne montre le montant payé, le "
                  "montant du rapport et la part retenue."
                  : "Les paiements des autres frais rangés par MOIS du "
                  "paiement, élève par élève."),
              style: const TextStyle(fontSize: 12, color: Colors.indigo),
            ),
          ),
          const SizedBox(height: 12),
          _ChoixPeriode(
            fs: fs,
            periode: _periode,
            mois: _mois,
            onPeriode: (v) => setState(() => _periode = v),
            onMois: (v) => setState(() => _mois = v),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: ValueKey('mv_section_$_section'),
                initialValue: _section,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: "Section",
                    border: OutlineInputBorder(),
                    isDense: true),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text("Toutes")),
                  ...listeSections.map((s) =>
                      DropdownMenuItem<String?>(value: s, child: Text(s))),
                ],
                onChanged: (v) => setState(() {
                  _section = v;
                  _classe = null;
                }),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: ValueKey('mv_classe_${_section}_$_classe'),
                initialValue: _classe,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: "Classe",
                    border: OutlineInputBorder(),
                    isDense: true),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text("Toutes")),
                  ...classes.map((c) =>
                      DropdownMenuItem<String?>(value: c, child: Text(c))),
                ],
                onChanged: (v) => setState(() => _classe = v),
              ),
            ),
          ]),
          if (sources.length > 1) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              key: ValueKey('mv_source_$_source'),
              initialValue: _source,
              isExpanded: true,
              decoration: InputDecoration(
                  labelText: _retenu ? "Origine de l'argent" : "Type de frais",
                  border: const OutlineInputBorder(),
                  isDense: true),
              items: [
                const DropdownMenuItem<String?>(
                    value: null, child: Text("Tous")),
                ...sources.entries.map((e) => DropdownMenuItem<String?>(
                    value: e.key, child: Text(e.value))),
              ],
              onChanged: (v) => setState(() => _source = v),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_retenu) ...[
                    _ligne("Payé réellement (paiements concernés)",
                        totalReel, Colors.green.shade800),
                    _ligne("Affiché sur les rapports", totalReel - total,
                        Colors.blueGrey),
                  ],
                  _ligne(_retenu ? "Argent retenu" : "Total reçu", total,
                      Colors.indigo,
                      gras: true),
                  Text("$nb paiement(s)",
                      style:
                      const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (groupes.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text("Aucun paiement pour ce choix.",
                    style: TextStyle(color: Colors.grey)),
              ),
            )
          else
            ...groupes.entries.map((e) {
              final double st = e.value.fold(0.0, (s, m) => s + m.montant);
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ExpansionTile(
                  initiallyExpanded: groupes.length == 1,
                  title: Text(fs.libelleGroupeMouvement(e.key, widget.parJour),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text("${e.value.length} paiement(s)"),
                  trailing: Text(_fc(st),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, color: Colors.indigo)),
                  children: e.value.map(_tuile).toList(),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _ligne(String l, double v, Color c, {bool gras = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(l,
              style: TextStyle(
                  fontWeight: gras ? FontWeight.bold : FontWeight.normal)),
        ),
        Text(_fc(v),
            style: TextStyle(
                color: c,
                fontWeight: gras ? FontWeight.bold : FontWeight.w600)),
      ],
    ),
  );

  Widget _tuile(MouvementCaisse m) {
    String two(int n) => n.toString().padLeft(2, '0');
    final d = m.date;
    final String quand = d == null
        ? "Date inconnue"
        : (widget.parJour
        ? (d.hour == 0 && d.minute == 0
        ? "Heure inconnue"
        : "${two(d.hour)}:${two(d.minute)}")
        : "${two(d.day)}/${two(d.month)}/${d.year}");
    return ListTile(
      dense: true,
      title: Text(m.eleveNom),
      subtitle: Text(
        "${m.section.isEmpty ? '-' : m.section} — "
            "${m.classe.isEmpty ? '-' : m.classe}\n"
            "${m.libelle} • $quand"
            "${_retenu ? '\nPayé : ${_fc(m.montantReel)} • Rapport : ${_fc(m.montantReel - m.montant)}' : ''}",
        style: const TextStyle(fontSize: 11),
      ),
      isThreeLine: true,
      trailing: Text(_fc(m.montant),
          style: const TextStyle(fontWeight: FontWeight.bold)),
    );
  }
}

// ============================================================================
// AUTRES RÉPARTITIONS (PAR SECTION)
// ============================================================================
class RepartitionCaisseSectionsScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  final String caisse;

  const RepartitionCaisseSectionsScreen({
    super.key,
    required this.fraisScolaires,
    required this.caisse,
  });

  @override
  State<RepartitionCaisseSectionsScreen> createState() =>
      _RepartitionCaisseSectionsScreenState();
}

class _RepartitionCaisseSectionsScreenState
    extends State<RepartitionCaisseSectionsScreen> {
  late String _periode;
  late String _mois;
  String? _section;

  FraisScolaires get fs => widget.fraisScolaires;

  @override
  void initState() {
    super.initState();
    _periode = 'year';
    _mois = _moisInitial(fs);
  }

  String get _periodeCalc => _periode == 'mois' ? 'month' : _periode;
  String? get _moisCalc => _periode == 'mois' ? _mois : null;

  @override
  Widget build(BuildContext context) {
    final global = fs.computeDepensesStatsCaisse(widget.caisse, _periodeCalc,
        mois: _moisCalc);
    final actives = global.sections
        .where((s) => s.collecte != 0 || s.total != 0 || s.totalEntrees != 0)
        .toList();
    int rang(String s) {
      final i = fs.config.sections.indexOf(s);
      return i < 0 ? 1 << 20 : i;
    }

    actives.sort((a, b) {
      final c = rang(a.section).compareTo(rang(b.section));
      return c != 0 ? c : a.section.compareTo(b.section);
    });
    final noms = actives.map((s) => s.section).toList();
    if (_section != null && !noms.contains(_section)) _section = null;
    _section ??= noms.isEmpty ? null : noms.first;

    final detail = _section == null
        ? null
        : fs.computeDepensesStatsCaisse(widget.caisse, _periodeCalc,
        mois: _moisCalc, sectionFilter: _section);
    final ordre = fs.rubriquesCaisse(widget.caisse).map((r) => r.nom).toList();

    return Scaffold(
      appBar: AppBar(
          title: Text("Répartitions par section — "
              "${libelleCaisse(widget.caisse)}")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.indigo.withAlpha(15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              "Les totaux par section sont BRUTS (avant dépenses). Dans le "
                  "détail d'une section, le « reste » de chaque rubrique "
                  "déduit les dépenses indépendantes et mixtes rattachées à "
                  "cette section. Les dépenses globales de l'école ne sont "
                  "pas déduites ici.",
              style: TextStyle(fontSize: 12, color: Colors.indigo),
            ),
          ),
          const SizedBox(height: 12),
          _ChoixPeriode(
            fs: fs,
            periode: _periode,
            mois: _mois,
            onPeriode: (v) => setState(() => _periode = v),
            onMois: (v) => setState(() => _mois = v),
          ),
          const SizedBox(height: 16),
          const Text("Vue d'ensemble par section",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (actives.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text("Aucun mouvement sur cette période.",
                  style: TextStyle(color: Colors.grey)),
            ),
          ...actives.map((s) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(s.section,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: s.total > 0 || s.totalEntrees > 0
                  ? Text(
                  "Dépenses : -${_fc(s.total)}"
                      "${s.totalEntrees > 0 ? ' • Entrées : +${_fc(s.totalEntrees)}' : ''}",
                  style: const TextStyle(fontSize: 11))
                  : null,
              trailing: Text(_fc(s.collecte),
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.green)),
            ),
          )),
          if (detail != null) ...[
            const Divider(height: 32),
            const Text("Détail d'une section",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('rep_section_${_section}_${noms.join('|')}'),
              initialValue: _section,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: "Section", border: OutlineInputBorder()),
              items: noms
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) => setState(() => _section = v),
            ),
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                title: const Text("Collecté dans cette section"),
                trailing: Text(_fc(detail.totalCollecte),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.green)),
              ),
            ),
            ...(() {
              final liste = detail.rubriques
                  .where((r) =>
              r.collecte != 0 || r.total != 0 || r.totalEntrees != 0)
                  .toList();
              liste.sort((a, b) {
                int ia = ordre.indexOf(a.rubrique);
                int ib = ordre.indexOf(b.rubrique);
                if (ia < 0) ia = 1 << 20;
                if (ib < 0) ib = 1 << 20;
                final c = ia.compareTo(ib);
                return c != 0 ? c : a.rubrique.compareTo(b.rubrique);
              });
              return liste.map((r) => ListTile(
                title: Text(r.rubrique),
                subtitle: Text(
                  "${r.pourcentage > 0 && r.pourcentage < 100 ? '${r.pourcentage}% • ' : ''}"
                      "Part : ${_fc(r.collecte)}"
                      "${r.total > 0 ? ' • Dépenses : -${_fc(r.total)}' : ''}"
                      "${r.totalEntrees > 0 ? ' • Entrées : +${_fc(r.totalEntrees)}' : ''}",
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Text(_fc(r.reste),
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: r.reste >= 0 ? Colors.black87 : Colors.red)),
              ));
            })(),
          ],
        ],
      ),
    );
  }
}

// ============================================================================
// COURBE D'ÉVOLUTION
// ============================================================================
class EvolutionCaisseScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  final String caisse;

  const EvolutionCaisseScreen({
    super.key,
    required this.fraisScolaires,
    required this.caisse,
  });

  @override
  State<EvolutionCaisseScreen> createState() => _EvolutionCaisseScreenState();
}

class _EvolutionCaisseScreenState extends State<EvolutionCaisseScreen> {
  String? _section;
  String? _classe;
  bool _cumul = false;

  static const List<String> _moisCourts = [
    'Sep', 'Oct', 'Nov', 'Déc', 'Jan', 'Fév', 'Mar', 'Avr', 'Mai', 'Jun'
  ];

  FraisScolaires get fs => widget.fraisScolaires;

  @override
  Widget build(BuildContext context) {
    final tous = fs.mouvementsCaisse(widget.caisse);
    final sections = <String>{for (final m in tous) m.section}
      ..removeWhere((s) => s.isEmpty);
    final listeSections = [
      ...fs.config.sections.where(sections.contains),
      ...(sections.where((s) => !fs.config.sections.contains(s)).toList()
        ..sort()),
    ];
    final classes = (<String>{
      for (final m in tous)
        if (_section == null || m.section == _section) m.classe
    }..removeWhere((c) => c.isEmpty))
        .toList()
      ..sort();
    if (_classe != null && !classes.contains(_classe)) _classe = null;

    final brut = fs.evolutionMensuelleCaisse(widget.caisse,
        section: _section, classe: _classe);
    final List<double> valeurs;
    if (_cumul) {
      double run = 0;
      valeurs = brut.map((v) => run += v).toList();
    } else {
      valeurs = brut;
    }
    final double total = brut.fold(0.0, (a, b) => a + b);
    final double maxY = valeurs.isEmpty
        ? 100
        : (valeurs.reduce((a, b) => a > b ? a : b) * 1.2)
        .clamp(100, double.infinity)
        .toDouble();
    final int n = valeurs.length;

    return Scaffold(
      appBar: AppBar(
          title: Text("Courbe d'évolution — ${libelleCaisse(widget.caisse)}")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: ValueKey('evo_section_$_section'),
                initialValue: _section,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: "Section",
                    border: OutlineInputBorder(),
                    isDense: true),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text("Toute l'école")),
                  ...listeSections.map((s) =>
                      DropdownMenuItem<String?>(value: s, child: Text(s))),
                ],
                onChanged: (v) => setState(() {
                  _section = v;
                  _classe = null;
                }),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String?>(
                key: ValueKey('evo_classe_${_section}_$_classe'),
                initialValue: _classe,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: "Classe",
                    border: OutlineInputBorder(),
                    isDense: true),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text("Toutes")),
                  ...classes.map((c) =>
                      DropdownMenuItem<String?>(value: c, child: Text(c))),
                ],
                onChanged: (v) => setState(() => _classe = v),
              ),
            ),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _cumul,
            onChanged: (v) => setState(() => _cumul = v),
            title: const Text("Vue cumulée"),
            subtitle: const Text("Additionne les mois au fur et à mesure."),
          ),
          Text("Total de l'année : ${_fc(total)}",
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.indigo)),
          const SizedBox(height: 16),
          if (total == 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text("Aucune donnée pour cette sélection.",
                    style: TextStyle(color: Colors.grey)),
              ),
            )
          else
            SizedBox(
              height: 300,
              child: Padding(
                padding: const EdgeInsets.only(right: 16, top: 8),
                child: LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: (n - 1).toDouble(),
                    minY: 0,
                    maxY: maxY,
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: maxY / 4,
                    ),
                    borderData: FlBorderData(
                      show: true,
                      border: Border(
                        bottom: BorderSide(color: Colors.grey.shade400),
                        left: BorderSide(color: Colors.grey.shade400),
                      ),
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false)),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          interval: 1,
                          getTitlesWidget: (value, meta) {
                            final i = value.toInt();
                            if (i < 0 || i >= _moisCourts.length) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(_moisCourts[i],
                                  style: const TextStyle(fontSize: 11)),
                            );
                          },
                        ),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 56,
                          interval: maxY / 4,
                          getTitlesWidget: (value, meta) => Text(
                            value >= 1000
                                ? "${(value / 1000).toStringAsFixed(0)}k"
                                : value.toStringAsFixed(0),
                            style: const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: [
                          for (int i = 0; i < n; i++)
                            FlSpot(i.toDouble(), valeurs[i]),
                        ],
                        isCurved: true,
                        curveSmoothness: 0.25,
                        color: Colors.teal,
                        barWidth: 3,
                        dotData: const FlDotData(show: true),
                        belowBarData: BarAreaData(
                          show: true,
                          color: Colors.teal.withAlpha(30),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 16),
          ...List.generate(n, (i) => ListTile(
            dense: true,
            title: Text(fs.months[i]),
            trailing: Text(_fc(brut[i]),
                style: const TextStyle(fontWeight: FontWeight.w600)),
          )),
        ],
      ),
    );
  }
}
