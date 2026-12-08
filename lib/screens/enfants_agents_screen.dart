import 'package:flutter/material.dart';
import '../frais_scolaires.dart';
import '../models.dart';

// ============================================================================
// ⚡ ENFANTS DES AGENTS DE L'ÉCOLE
// ----------------------------------------------------------------------------
// Les enfants des professeurs et du personnel restent dans la liste des
// élèves, mais leur argent est déposé à l'administration (pas à la caisse).
// Cet écran permet de :
//   • marquer un élève comme enfant d'agent (et le retirer) ;
//   • CONFIRMER qu'un ou plusieurs mois sont payés (ou un montant) : le reçu
//     sort comme d'habitude et le parent est prévenu sur son téléphone ;
//   • confirmer les autres frais de ces enfants ;
//   • annuler un paiement directement, sans demander d'autorisation ;
//   • voir qui est en ordre ou pas, et imprimer leurs propres rapports.
// Rien de tout cela n'entre dans la caisse ni dans les rapports généraux.
// ============================================================================

const Color _kBrun = Color(0xFF6D4C41);

const List<String> _kFonctionsAgent = [
  'Enseignant(e)',
  'Préfet / Directeur',
  'Directeur des études',
  'Secrétaire',
  'Comptable / Économe',
  'Surveillant(e)',
  'Sentinelle',
  "Personnel d'entretien",
  'Chauffeur',
  'Autre',
];

class EnfantsAgentsScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;
  const EnfantsAgentsScreen({super.key, required this.fraisScolaires});

  @override
  State<EnfantsAgentsScreen> createState() => _EnfantsAgentsScreenState();
}

class _EnfantsAgentsScreenState extends State<EnfantsAgentsScreen> {
  FraisScolaires get fs => widget.fraisScolaires;

  final TextEditingController _recherche = TextEditingController();
  String? _section;
  String? _classe;
  FiltreOrdreAgents _filtre = FiltreOrdreAgents.tous;
  late List<String> _mois;
  bool _occupe = false;

  @override
  void initState() {
    super.initState();
    _mois = fs.moisJusquAuMoisCourant();
    _recherche.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _recherche.dispose();
    super.dispose();
  }

  void _snack(String msg, {Color? couleur}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: couleur,
      duration: const Duration(seconds: 5),
    ));
  }

  String _nom(Eleve e) =>
      '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _fc(double v) => '${formatMontant(v)} FC';

  String _dateAffDt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  List<String> _sections() {
    final set = <String>{...fs.config.sections};
    for (final e in fs.enfantsAgents) {
      if (e.section.trim().isNotEmpty) set.add(e.section);
    }
    return set.toList();
  }

  List<String> _classes() {
    final set = <String>{};
    for (final e in fs.enfantsAgents) {
      if (_section != null && e.section != _section) continue;
      if (e.classe.trim().isNotEmpty) set.add(e.classe);
    }
    final l = set.toList()..sort();
    return l;
  }

  // ==========================================================================
  // AJOUTER / MODIFIER / RETIRER
  // ==========================================================================

  Future<void> _ajouterEnfant() async {
    final Eleve? choisi = await showDialog<Eleve>(
      context: context,
      builder: (_) => _ChoixEleveDialog(fs: fs),
    );
    if (choisi == null || !mounted) return;
    await _editerAgent(choisi, nouveau: true);
  }

  Future<void> _editerAgent(Eleve e, {bool nouveau = false}) async {
    final nomCtrl = TextEditingController(text: e.agentNom);
    String? fonction =
    e.agentFonction.trim().isEmpty ? null : e.agentFonction.trim();
    final autreCtrl = TextEditingController(
        text: fonction != null && !_kFonctionsAgent.contains(fonction)
            ? fonction
            : '');
    if (fonction != null && !_kFonctionsAgent.contains(fonction)) {
      fonction = 'Autre';
    }
    final double dejaPaye = fs.getStudentTotalPaid(e);

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(nouveau ? "Nouvel enfant d'agent" : "Agent (parent)"),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_nom(e),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 15)),
                  Text('${e.classe} — ${e.section}  •  ID ${e.id}',
                      style: const TextStyle(color: Colors.grey)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: nomCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: "Nom de l'agent (parent)",
                      hintText: "Ex : M. Kabamba Jean",
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: fonction,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: "Fonction à l'école",
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final f in _kFonctionsAgent)
                        DropdownMenuItem(value: f, child: Text(f)),
                    ],
                    onChanged: (v) => setD(() => fonction = v),
                  ),
                  if (fonction == 'Autre') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: autreCtrl,
                      decoration: const InputDecoration(
                        labelText: "Préciser la fonction",
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (nouveau) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _kBrun.withAlpha(20),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _kBrun.withAlpha(120)),
                      ),
                      child: Text(
                        "Cet élève reste dans la liste des élèves. Ses "
                            "paiements seront confirmés ici (argent déposé à "
                            "l'administration) et ne seront plus comptés dans "
                            "la caisse ni dans les rapports généraux."
                            "${dejaPaye > 0.5 ? "\n\n⚠️ Il a déjà ${_fc(dejaPaye)} enregistrés : ce montant sortira aussi des totaux de la caisse." : ''}",
                        style: const TextStyle(fontSize: 12.5, color: _kBrun),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Annuler")),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _kBrun, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(nouveau ? "Ajouter" : "Enregistrer"),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final String f = fonction == 'Autre'
        ? (autreCtrl.text.trim().isEmpty ? 'Autre' : autreCtrl.text.trim())
        : (fonction ?? '');
    await fs.definirEnfantAgent(e,
        actif: true, agentNom: nomCtrl.text, agentFonction: f);
    if (!mounted) return;
    setState(() {});
    _snack(nouveau
        ? "✅ ${_nom(e)} ajouté(e) aux enfants des agents."
        : "✅ Informations de l'agent enregistrées.",
        couleur: Colors.green);
  }

  Future<void> _retirer(Eleve e) async {
    final double paye = fs.getStudentTotalPaid(e);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Retirer des enfants d'agents"),
        content: Text(
          "${_nom(e)} redevient un élève ordinaire : ses prochains paiements "
              "passeront par la caisse."
              "${paye > 0.5 ? "\n\n⚠️ Les ${_fc(paye)} déjà confirmés seront alors comptés dans la caisse et les rapports généraux. Si cet argent est resté à l'administration, annulez d'abord ces paiements." : ''}",
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Annuler")),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Retirer"),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await fs.definirEnfantAgent(e, actif: false);
    if (!mounted) return;
    setState(() {});
    _snack("${_nom(e)} n'est plus dans les enfants d'agents.");
  }

  // ==========================================================================
  // CONFIRMER DES PAIEMENTS
  // ==========================================================================

  Future<DateTime?> _choisirDate(DateTime initiale) => showDatePicker(
    context: context,
    initialDate: initiale,
    firstDate: DateTime(2000),
    lastDate: DateTime.now(),
    helpText: "Date du dépôt à l'administration",
  );

  Future<void> _confirmerMois(Eleve e) async {
    final nonSoldes = fs.moisNonSoldesEnfantAgent(e);
    if (nonSoldes.isEmpty) {
      _snack("Tous les mois de l'année sont déjà confirmés pour ${_nom(e)}.");
      return;
    }
    final Set<String> coches = {};
    DateTime date = DateTime.now();
    final courant = fs.moisJusquAuMoisCourant();

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final double total = coches.fold(
            0.0, (s, m) => s + fs.resteMoisEnfantAgent(e, m));
        return AlertDialog(
          title: const Text("Confirmer des mois payés"),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_nom(e),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text(
                  "Cochez les mois que l'agent a fini de payer à "
                      "l'administration. Chaque mois coché est soldé.",
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  ActionChip(
                    avatar: const Icon(Icons.done_all, size: 16),
                    label: const Text("Jusqu'au mois en cours"),
                    onPressed: () => setD(() {
                      coches
                        ..clear()
                        ..addAll(nonSoldes.where(courant.contains));
                    }),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.clear, size: 16),
                    label: const Text("Rien"),
                    onPressed: () => setD(coches.clear),
                  ),
                ]),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in nonSoldes)
                        CheckboxListTile(
                          dense: true,
                          value: coches.contains(m),
                          activeColor: _kBrun,
                          title: Text(m),
                          subtitle: Text(
                            (e.paid[m] ?? 0) > 0.5
                                ? "Reste ${_fc(fs.resteMoisEnfantAgent(e, m))} "
                                "(déjà ${_fc(e.paid[m] ?? 0)})"
                                : "Montant ${_fc(fs.resteMoisEnfantAgent(e, m))}",
                          ),
                          onChanged: (v) => setD(() {
                            if (v == true) {
                              coches.add(m);
                            } else {
                              coches.remove(m);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
                const Divider(),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event, color: _kBrun),
                  title: Text("Date du dépôt : ${_dateAffDt(date)}"),
                  trailing: TextButton(
                    child: const Text("Changer"),
                    onPressed: () async {
                      final d = await _choisirDate(date);
                      if (d != null) setD(() => date = d);
                    },
                  ),
                ),
                Text("Total confirmé : ${_fc(total)}",
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, color: _kBrun)),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Annuler")),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _kBrun, foregroundColor: Colors.white),
              icon: const Icon(Icons.verified),
              label: const Text("Confirmer et imprimer"),
              onPressed:
              coches.isEmpty ? null : () => Navigator.pop(ctx, true),
            ),
          ],
        );
      }),
    );
    if (ok != true || coches.isEmpty) return;
    setState(() => _occupe = true);
    try {
      final txs =
      await fs.confirmerMoisEnfantAgent(e, coches.toList(), date: date);
      final int imprimes = await fs.imprimerRecusEnfantAgent(e, txs);
      _snackResultat(e, txs, imprimes);
    } catch (err) {
      _snack("Erreur : $err", couleur: Colors.red);
    }
    if (mounted) setState(() => _occupe = false);
  }

  Future<void> _confirmerMontant(Eleve e) async {
    final reste = fs.moisNonSoldesEnfantAgent(e)
        .fold(0.0, (s, m) => s + fs.resteMoisEnfantAgent(e, m));
    if (reste <= 0) {
      _snack("Tous les mois de l'année sont déjà confirmés pour ${_nom(e)}.");
      return;
    }
    final ctrl = TextEditingController();
    DateTime date = DateTime.now();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text("Confirmer un montant"),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_nom(e),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                  "Le montant est réparti à partir du premier mois non "
                      "soldé (${fs.moisNonSoldesEnfantAgent(e).first}), "
                      "comme un paiement normal. Reste de l'année : ${_fc(reste)}.",
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: "Montant déposé (FC)",
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event, color: _kBrun),
                  title: Text("Date du dépôt : ${_dateAffDt(date)}"),
                  trailing: TextButton(
                    child: const Text("Changer"),
                    onPressed: () async {
                      final d = await _choisirDate(date);
                      if (d != null) setD(() => date = d);
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Annuler")),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _kBrun, foregroundColor: Colors.white),
              icon: const Icon(Icons.verified),
              label: const Text("Confirmer et imprimer"),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    final double? montant =
    double.tryParse(ctrl.text.replaceAll(' ', '').replaceAll(',', '.'));
    ctrl.dispose();
    if (ok != true) return;
    if (montant == null || montant <= 0) {
      _snack("Montant invalide.", couleur: Colors.orange);
      return;
    }
    if (montant > reste + 0.5) {
      _snack(
          "Le montant (${_fc(montant)}) dépasse le reste de l'année "
              "(${_fc(reste)}). Corrigez le montant.",
          couleur: Colors.red);
      return;
    }
    setState(() => _occupe = true);
    try {
      final txs = await fs.confirmerMontantEnfantAgent(e, montant, date: date);
      final int imprimes = await fs.imprimerRecusEnfantAgent(e, txs);
      _snackResultat(e, txs, imprimes);
    } catch (err) {
      _snack("Erreur : $err", couleur: Colors.red);
    }
    if (mounted) setState(() => _occupe = false);
  }

  void _snackResultat(
      Eleve e, List<Map<String, dynamic>> txs, int imprimes) {
    if (txs.isEmpty) {
      _snack("Aucun paiement créé.", couleur: Colors.orange);
      return;
    }
    final double total = txs.fold(
        0.0, (s, t) => s + ((t['amount'] as num?)?.toDouble() ?? 0));
    final mois = txs.map((t) => t['mois']).toSet().join(', ');
    final recus = imprimes == txs.length
        ? "reçu(s) imprimé(s)"
        : (imprimes == 0
        ? "reçu(s) en attente d'impression"
        : "$imprimes/${txs.length} reçu(s) imprimé(s)");
    _snack(
        "✅ ${_nom(e)} : ${_fc(total)} confirmés ($mois) — $recus. "
            "Le parent est prévenu sur son téléphone.",
        couleur: imprimes == txs.length ? Colors.green : Colors.orange);
  }

  // ==========================================================================
  // AUTRES FRAIS
  // ==========================================================================

  Future<void> _confirmerAutreFrais(Eleve e) async {
    final frais = fs.autresFraisPourEnfantAgent(e)
        .where((f) => !fs.getStatutAutreFrais(f, e).solde)
        .toList();
    if (frais.isEmpty) {
      _snack("Aucun autre frais à confirmer pour ${_nom(e)}.");
      return;
    }
    AutreFrais choisi = frais.first;
    bool libre = false;
    final ctrl = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final st = fs.getStatutAutreFrais(choisi, e);
        final double prochain =
        st.prochaine != null ? st.montantProchain : st.reste;
        return AlertDialog(
          title: const Text("Confirmer un autre frais"),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_nom(e),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                DropdownButtonFormField<AutreFrais>(
                  initialValue: choisi,
                  isExpanded: true,
                  decoration: const InputDecoration(
                      labelText: "Frais", border: OutlineInputBorder()),
                  items: [
                    for (final f in frais)
                      DropdownMenuItem(value: f, child: Text(f.nom)),
                  ],
                  onChanged: (v) => setD(() {
                    if (v != null) choisi = v;
                  }),
                ),
                const SizedBox(height: 10),
                Text(
                  "Déjà confirmé : ${_fc(st.totalPaye)}  •  "
                      "Reste : ${_fc(st.reste)}"
                      "${st.prochaine != null ? "\nProchaine tranche : ${st.prochaine!.nom} (${_fc(st.montantProchain)})" : ''}",
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: _kBrun,
                  title: const Text("Autre montant (paiement partiel)"),
                  value: libre,
                  onChanged: (v) => setD(() => libre = v),
                ),
                if (libre)
                  TextField(
                    controller: ctrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: "Montant déposé (FC)",
                      border: OutlineInputBorder(),
                    ),
                  )
                else
                  Text("Montant confirmé : ${_fc(prochain)}",
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, color: _kBrun)),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Annuler")),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _kBrun, foregroundColor: Colors.white),
              icon: const Icon(Icons.verified),
              label: const Text("Confirmer et imprimer"),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        );
      }),
    );
    final double? montant = libre
        ? double.tryParse(ctrl.text.replaceAll(' ', '').replaceAll(',', '.'))
        : null;
    ctrl.dispose();
    if (ok != true) return;
    if (libre && (montant == null || montant <= 0)) {
      _snack("Montant invalide.", couleur: Colors.orange);
      return;
    }
    setState(() => _occupe = true);
    try {
      final r = await fs.confirmerAutreFraisEnfantAgent(
          eleve: e, frais: choisi, montant: montant);
      _snack(
          "✅ ${choisi.nom} : ${_fc(r.paiement.montant)} confirmés pour "
              "${_nom(e)} — ${r.imprime ? 'reçu imprimé' : "reçu en attente d'impression"}.",
          couleur: r.imprime ? Colors.green : Colors.orange);
    } catch (err) {
      _snack("❌ $err", couleur: Colors.red);
    }
    if (mounted) setState(() => _occupe = false);
  }

  // ==========================================================================
  // DÉTAIL D'UN ENFANT
  // ==========================================================================

  Future<void> _ouvrirDetail(Eleve e) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _DetailEnfantAgentScreen(
          fs: fs,
          eleve: e,
          onConfirmerMois: () => _confirmerMois(e),
          onConfirmerMontant: () => _confirmerMontant(e),
          onAutreFrais: () => _confirmerAutreFrais(e),
          onEditerAgent: () => _editerAgent(e),
          onRetirer: () => _retirer(e),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  // ==========================================================================
  // RAPPORTS
  // ==========================================================================

  Future<void> _genererPdf(String type) async {
    setState(() => _occupe = true);
    Map<String, dynamic> r;
    try {
      if (type == 'liste') {
        r = await fs.genererListeEnfantsAgentsPdf(
            section: _section, classe: _classe, city: fs.lastReportCity);
      } else {
        final filtre = type == 'enOrdre'
            ? FiltreOrdreAgents.enOrdre
            : (type == 'pasEnOrdre'
            ? FiltreOrdreAgents.pasEnOrdre
            : FiltreOrdreAgents.tous);
        r = await fs.genererRapportEnfantsAgentsPdf(
          mois: _mois,
          filtre: filtre,
          section: _section,
          classe: _classe,
          city: fs.lastReportCity,
        );
      }
    } catch (err) {
      r = {'success': false, 'error': err.toString()};
    }
    if (!mounted) return;
    setState(() => _occupe = false);
    if (r['success'] == true) {
      _snack("📄 PDF enregistré : ${r['path']}", couleur: Colors.green);
    } else {
      _snack("Erreur PDF : ${r['error']}", couleur: Colors.red);
    }
  }

  Future<void> _choisirMois() async {
    final Set<String> sel = {..._mois};
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text("Mois examinés"),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(spacing: 8, children: [
                  ActionChip(
                    label: const Text("Jusqu'au mois en cours"),
                    onPressed: () => setD(() => sel
                      ..clear()
                      ..addAll(fs.moisJusquAuMoisCourant())),
                  ),
                  ActionChip(
                    label: const Text("Toute l'année"),
                    onPressed: () => setD(() => sel
                      ..clear()
                      ..addAll(fs.months)),
                  ),
                ]),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final m in fs.months)
                      CheckboxListTile(
                        dense: true,
                        activeColor: _kBrun,
                        value: sel.contains(m),
                        title: Text(m),
                        onChanged: (v) => setD(() {
                          if (v == true) {
                            sel.add(m);
                          } else {
                            sel.remove(m);
                          }
                        }),
                      ),
                  ]),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Annuler")),
            ElevatedButton(
              onPressed: sel.isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text("Appliquer"),
            ),
          ],
        ),
      ),
    );
    if (ok == true && sel.isNotEmpty) {
      setState(() => _mois = fs.trierMoisScolaires(sel));
    }
  }

  // ==========================================================================
  // INTERFACE
  // ==========================================================================

  @override
  Widget build(BuildContext context) {
    final sections = _sections();
    if (_section != null && !sections.contains(_section)) _section = null;
    final classes = _classes();
    if (_classe != null && !classes.contains(_classe)) _classe = null;

    final toutes = fs.situationsEnfantsAgents(
        mois: _mois, section: _section, classe: _classe);
    final liste = fs.situationsEnfantsAgents(
      mois: _mois,
      filtre: _filtre,
      section: _section,
      classe: _classe,
      recherche: _recherche.text,
    );
    final int nbEnOrdre = toutes.where((s) => s.enOrdre).length;
    final double totalPaye = toutes.fold(0.0, (a, s) => a + s.paye);
    final double totalReste = toutes.fold(0.0, (a, s) => a + s.reste);
    final double totalAutres =
    toutes.fold(0.0, (a, s) => a + s.autresFraisPayes);

    return Scaffold(
      appBar: AppBar(
        title: const Text("Enfants des agents"),
        backgroundColor: _kBrun,
        foregroundColor: Colors.white,
        actions: [
          PopupMenuButton<String>(
            tooltip: "Rapports PDF",
            icon: const Icon(Icons.picture_as_pdf),
            enabled: !_occupe,
            onSelected: _genererPdf,
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'tous',
                  child: ListTile(
                      leading: Icon(Icons.summarize),
                      title: Text("Rapport de paiement (tous)"))),
              PopupMenuItem(
                  value: 'enOrdre',
                  child: ListTile(
                      leading: Icon(Icons.check_circle, color: Colors.green),
                      title: Text("Liste des enfants EN ORDRE"))),
              PopupMenuItem(
                  value: 'pasEnOrdre',
                  child: ListTile(
                      leading: Icon(Icons.cancel, color: Colors.red),
                      title: Text("Liste des enfants PAS EN ORDRE"))),
              PopupMenuItem(
                  value: 'liste',
                  child: ListTile(
                      leading: Icon(Icons.list_alt),
                      title: Text("Liste simple des enfants d'agents"))),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _kBrun,
        foregroundColor: Colors.white,
        onPressed: _occupe ? null : _ajouterEnfant,
        icon: const Icon(Icons.person_add),
        label: const Text("Ajouter un enfant d'agent"),
      ),
      body: Column(
        children: [
          if (_occupe) const LinearProgressIndicator(color: _kBrun),
          Container(
            width: double.infinity,
            color: _kBrun.withAlpha(18),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "L'argent de ces enfants est déposé à l'administration : "
                      "il n'entre ni dans la caisse ni dans les rapports "
                      "généraux. Les reçus sortent normalement et les parents "
                      "sont prévenus sur leur téléphone.",
                  style: TextStyle(fontSize: 12, color: _kBrun),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _chiffre("Enfants", '${toutes.length}', Colors.indigo),
                    _chiffre("En ordre", '$nbEnOrdre / ${toutes.length}',
                        Colors.green.shade700),
                    _chiffre("Confirmé", _fc(totalPaye), Colors.green.shade700),
                    _chiffre("Reste", _fc(totalReste), Colors.red.shade700),
                    _chiffre("Autres frais", _fc(totalAutres), _kBrun),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 260,
                  child: TextField(
                    controller: _recherche,
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search),
                      hintText: "Élève, agent, ID…",
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                DropdownButton<String?>(
                  value: _section,
                  hint: const Text("Toutes les sections"),
                  items: [
                    const DropdownMenuItem<String?>(
                        value: null, child: Text("Toutes les sections")),
                    for (final s in sections)
                      DropdownMenuItem<String?>(value: s, child: Text(s)),
                  ],
                  onChanged: (v) => setState(() {
                    _section = v;
                    _classe = null;
                  }),
                ),
                DropdownButton<String?>(
                  value: _classe,
                  hint: const Text("Toutes les classes"),
                  items: [
                    const DropdownMenuItem<String?>(
                        value: null, child: Text("Toutes les classes")),
                    for (final c in classes)
                      DropdownMenuItem<String?>(value: c, child: Text(c)),
                  ],
                  onChanged: (v) => setState(() => _classe = v),
                ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_month, size: 18),
                  label: Text("Mois : ${fs.libelleMoisAgents(_mois)}"),
                  onPressed: _choisirMois,
                ),
                SegmentedButton<FiltreOrdreAgents>(
                  segments: const [
                    ButtonSegment(
                        value: FiltreOrdreAgents.tous, label: Text("Tous")),
                    ButtonSegment(
                        value: FiltreOrdreAgents.enOrdre,
                        label: Text("En ordre")),
                    ButtonSegment(
                        value: FiltreOrdreAgents.pasEnOrdre,
                        label: Text("Pas en ordre")),
                  ],
                  selected: {_filtre},
                  onSelectionChanged: (s) =>
                      setState(() => _filtre = s.first),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: liste.isEmpty
                ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  fs.enfantsAgents.isEmpty
                      ? "Aucun enfant d'agent pour le moment.\n\n"
                      "Appuyez sur « Ajouter un enfant d'agent » et "
                      "choisissez l'élève dans la liste des élèves."
                      : "Aucun enfant ne correspond à ces filtres.",
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            )
                : ListView.builder(
              padding: const EdgeInsets.only(bottom: 90),
              itemCount: liste.length,
              itemBuilder: (_, i) => _carte(liste[i]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chiffre(String titre, String valeur, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: c.withAlpha(120)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(titre, style: TextStyle(fontSize: 11, color: c)),
        Text(valeur,
            style: TextStyle(
                fontSize: 15, fontWeight: FontWeight.bold, color: c)),
      ],
    ),
  );

  Widget _carte(SituationEnfantAgent s) {
    final e = s.eleve;
    final agent = [e.agentNom, e.agentFonction]
        .where((x) => x.trim().isNotEmpty)
        .join(' — ');
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: InkWell(
        onTap: () => _ouvrirDetail(e),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor:
                    s.enOrdre ? Colors.green.shade100 : Colors.red.shade100,
                    child: Icon(
                      s.enOrdre ? Icons.check : Icons.priority_high,
                      color: s.enOrdre
                          ? Colors.green.shade800
                          : Colors.red.shade800,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_nom(e),
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 15)),
                        Text('${e.classe} — ${e.section}  •  ID ${e.id}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey)),
                        if (agent.isNotEmpty)
                          Text('👔 $agent',
                              style: const TextStyle(
                                  fontSize: 12.5, color: _kBrun)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(s.enOrdre ? "EN ORDRE" : "PAS EN ORDRE",
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: s.enOrdre
                                  ? Colors.green.shade800
                                  : Colors.red.shade800)),
                      Text("Confirmé ${_fc(s.paye)}",
                          style: const TextStyle(fontSize: 12)),
                      if (s.reste > 0)
                        Text("Reste ${_fc(s.reste)}",
                            style: TextStyle(
                                fontSize: 12, color: Colors.red.shade700)),
                    ],
                  ),
                  PopupMenuButton<String>(
                    enabled: !_occupe,
                    onSelected: (v) {
                      switch (v) {
                        case 'mois':
                          _confirmerMois(e);
                          break;
                        case 'montant':
                          _confirmerMontant(e);
                          break;
                        case 'autres':
                          _confirmerAutreFrais(e);
                          break;
                        case 'detail':
                          _ouvrirDetail(e);
                          break;
                        case 'agent':
                          _editerAgent(e);
                          break;
                        case 'retirer':
                          _retirer(e);
                          break;
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'mois',
                          child: Text("✅ Confirmer des mois payés")),
                      PopupMenuItem(
                          value: 'montant',
                          child: Text("💵 Confirmer un montant")),
                      PopupMenuItem(
                          value: 'autres',
                          child: Text("🧾 Confirmer un autre frais")),
                      PopupMenuItem(
                          value: 'detail',
                          child: Text("📋 Paiements / annuler / réimprimer")),
                      PopupMenuItem(
                          value: 'agent', child: Text("✏️ Modifier l'agent")),
                      PopupMenuItem(
                          value: 'retirer',
                          child: Text("🚫 Retirer des enfants d'agents")),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final m in s.mois) _pastilleMois(s, m),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pastilleMois(SituationEnfantAgent s, String m) {
    final Color c;
    if (s.moisPayes.contains(m)) {
      c = Colors.green.shade700;
    } else if (s.moisPartiels.contains(m)) {
      c = Colors.orange.shade800;
    } else {
      c = Colors.red.shade700;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: c.withAlpha(25),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withAlpha(140)),
      ),
      child: Text(m.length > 4 ? m.substring(0, 4) : m,
          style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600)),
    );
  }
}

// ============================================================================
// CHOIX D'UN ÉLÈVE (parmi les élèves qui ne sont pas encore enfants d'agents)
// ============================================================================

class _ChoixEleveDialog extends StatefulWidget {
  final FraisScolaires fs;
  const _ChoixEleveDialog({required this.fs});

  @override
  State<_ChoixEleveDialog> createState() => _ChoixEleveDialogState();
}

class _ChoixEleveDialogState extends State<_ChoixEleveDialog> {
  final TextEditingController _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _q.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.toLowerCase().trim();
    final eleves = widget.fs.currentData.eleves.where((e) {
      if (e.enfantAgent) return false;
      if (q.isEmpty) return true;
      return '${e.nom} ${e.postNom} ${e.prenom} ${e.id} ${e.classe}'
          .toLowerCase()
          .contains(q);
    }).toList()
      ..sort((a, b) => '${a.nom} ${a.postNom} ${a.prenom}'
          .toLowerCase()
          .compareTo('${b.nom} ${b.postNom} ${b.prenom}'.toLowerCase()));
    final affiches = eleves.take(200).toList();

    return AlertDialog(
      title: const Text("Choisir l'élève"),
      content: SizedBox(
        width: 480,
        height: 460,
        child: Column(
          children: [
            TextField(
              controller: _q,
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: "Nom, post-nom, prénom, ID ou classe",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            if (eleves.length > affiches.length)
              Text(
                  "${eleves.length} élèves — tapez un nom pour réduire la liste.",
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            Expanded(
              child: affiches.isEmpty
                  ? const Center(child: Text("Aucun élève trouvé."))
                  : ListView.builder(
                itemCount: affiches.length,
                itemBuilder: (_, i) {
                  final e = affiches[i];
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.person_outline),
                    title: Text('${e.nom} ${e.postNom} ${e.prenom}'),
                    subtitle:
                    Text('${e.classe} — ${e.section}  •  ID ${e.id}'),
                    onTap: () => Navigator.pop(context, e),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Annuler")),
      ],
    );
  }
}

// ============================================================================
// DÉTAIL D'UN ENFANT D'AGENT : paiements, annulation, réimpression
// ============================================================================

class _DetailEnfantAgentScreen extends StatefulWidget {
  final FraisScolaires fs;
  final Eleve eleve;
  final Future<void> Function() onConfirmerMois;
  final Future<void> Function() onConfirmerMontant;
  final Future<void> Function() onAutreFrais;
  final Future<void> Function() onEditerAgent;
  final Future<void> Function() onRetirer;

  const _DetailEnfantAgentScreen({
    required this.fs,
    required this.eleve,
    required this.onConfirmerMois,
    required this.onConfirmerMontant,
    required this.onAutreFrais,
    required this.onEditerAgent,
    required this.onRetirer,
  });

  @override
  State<_DetailEnfantAgentScreen> createState() =>
      _DetailEnfantAgentScreenState();
}

class _DetailEnfantAgentScreenState extends State<_DetailEnfantAgentScreen> {
  FraisScolaires get fs => widget.fs;
  Eleve get e => widget.eleve;
  bool _occupe = false;

  String _fc(double v) => '${formatMontant(v)} FC';

  String _dateAff(String iso) {
    final p = iso.split('-');
    if (p.length == 3 && p[0].length == 4) return '${p[2]}/${p[1]}/${p[0]}';
    return iso;
  }

  void _snack(String msg, {Color? couleur}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: couleur));
  }

  Future<void> _action(Future<void> Function() f) async {
    await f();
    if (!mounted) return;
    if (!e.enfantAgent) {
      Navigator.pop(context);
      return;
    }
    setState(() {});
  }

  Future<bool> _confirmerAnnulation(String quoi) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Annuler ce paiement"),
        content: Text(
          "Annuler $quoi de ${e.nom} ${e.postNom} ${e.prenom} ?\n\n"
              "Enfant d'agent : l'annulation est faite directement, sans "
              "autorisation. La caisse n'est pas touchée. Le parent verra la "
              "correction dans son application. L'annulation est notée dans "
              "le journal d'audit.",
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Non")),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Annuler le paiement"),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _annulerTx(Map<String, dynamic> t) async {
    final double m = (t['amount'] as num?)?.toDouble() ?? 0;
    if (!await _confirmerAnnulation(
        "le paiement de ${_fc(m)} (${t['mois']}, ${_dateAff(t['date']?.toString() ?? '')})")) {
      return;
    }
    setState(() => _occupe = true);
    try {
      await fs.annulerPaiementEnfantAgent(eleve: e, transaction: t);
      _snack("✅ Paiement de ${_fc(m)} annulé.", couleur: Colors.green);
    } catch (err) {
      _snack("Erreur : $err", couleur: Colors.red);
    }
    if (mounted) setState(() => _occupe = false);
  }

  Future<void> _reimprimerTx(Map<String, dynamic> t) async {
    setState(() => _occupe = true);
    final ok =
    await fs.forceReprintTransactionReceipt(eleve: e, transaction: t);
    if (!mounted) return;
    setState(() => _occupe = false);
    _snack(ok ? "🖨️ Reçu réimprimé." : "Aucune imprimante disponible.",
        couleur: ok ? Colors.green : Colors.orange);
  }

  Future<void> _annulerAutre(AutreFraisPaiement p) async {
    if (!await _confirmerAnnulation(
        "le paiement « ${p.autreFraisNom} » de ${_fc(p.montant)}")) {
      return;
    }
    setState(() => _occupe = true);
    try {
      await fs.annulerAutreFraisEnfantAgent(eleve: e, paiement: p);
      _snack("✅ Paiement « ${p.autreFraisNom} » annulé.",
          couleur: Colors.green);
    } catch (err) {
      _snack("Erreur : $err", couleur: Colors.red);
    }
    if (mounted) setState(() => _occupe = false);
  }

  Future<void> _reimprimerAutre(AutreFraisPaiement p) async {
    setState(() => _occupe = true);
    final ok = await fs.reimprimerAutreFraisEnfantAgent(eleve: e, paiement: p);
    if (!mounted) return;
    setState(() => _occupe = false);
    _snack(ok ? "🖨️ Reçu réimprimé." : "Aucune imprimante disponible.",
        couleur: ok ? Colors.green : Colors.orange);
  }

  @override
  Widget build(BuildContext context) {
    final txs = List<Map<String, dynamic>>.from(e.transactions)
      ..sort((a, b) {
        final c = (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString());
        if (c != 0) return c;
        return fs.months
            .indexOf(b['mois']?.toString() ?? '')
            .compareTo(fs.months.indexOf(a['mois']?.toString() ?? ''));
      });
    final autres = fs.paiementsAutresFraisEnfantAgent(e);
    final situationAnnee = fs.situationEnfantAgent(e, fs.months);
    final agent = [e.agentNom, e.agentFonction]
        .where((x) => x.trim().isNotEmpty)
        .join(' — ');

    return Scaffold(
      appBar: AppBar(
        title: Text('${e.nom} ${e.prenom}'),
        backgroundColor: _kBrun,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (_occupe) const LinearProgressIndicator(color: _kBrun),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${e.nom} ${e.postNom} ${e.prenom}',
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold)),
                  Text('${e.classe} — ${e.section}  •  ID ${e.id}',
                      style: const TextStyle(color: Colors.grey)),
                  const SizedBox(height: 4),
                  Text(agent.isEmpty ? "👔 Agent non renseigné" : '👔 $agent',
                      style: const TextStyle(color: _kBrun)),
                  const SizedBox(height: 10),
                  Text(
                    "Année : confirmé ${_fc(situationAnnee.paye)} sur "
                        "${_fc(situationAnnee.requis)} — reste ${_fc(situationAnnee.reste)}",
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 4, runSpacing: 4, children: [
                    for (final m in fs.months)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(m, style: const TextStyle(fontSize: 11)),
                        backgroundColor: situationAnnee.moisPayes.contains(m)
                            ? Colors.green.shade100
                            : (situationAnnee.moisPartiels.contains(m)
                            ? Colors.orange.shade100
                            : Colors.red.shade50),
                      ),
                  ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: _kBrun, foregroundColor: Colors.white),
                icon: const Icon(Icons.verified),
                label: const Text("Confirmer des mois payés"),
                onPressed: _occupe ? null : () => _action(widget.onConfirmerMois),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.payments),
                label: const Text("Confirmer un montant"),
                onPressed:
                _occupe ? null : () => _action(widget.onConfirmerMontant),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.request_page),
                label: const Text("Confirmer un autre frais"),
                onPressed: _occupe ? null : () => _action(widget.onAutreFrais),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.edit),
                label: const Text("Modifier l'agent"),
                onPressed: _occupe ? null : () => _action(widget.onEditerAgent),
              ),
              TextButton.icon(
                icon: const Icon(Icons.person_remove, color: Colors.red),
                label: const Text("Retirer des enfants d'agents",
                    style: TextStyle(color: Colors.red)),
                onPressed: _occupe ? null : () => _action(widget.onRetirer),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text("PAIEMENTS DE SCOLARITÉ CONFIRMÉS",
              style: TextStyle(fontWeight: FontWeight.bold, color: _kBrun)),
          const SizedBox(height: 4),
          if (txs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text("Aucun paiement.", style: TextStyle(color: Colors.grey)),
            )
          else
            for (final t in txs)
              Card(
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    t['receiptConfirmed'] == true
                        ? Icons.check_circle
                        : Icons.receipt_long,
                    color: t['receiptConfirmed'] == true
                        ? Colors.green
                        : Colors.indigo,
                  ),
                  title: Text(
                      "${t['mois'] ?? ''} — ${_fc((t['amount'] as num?)?.toDouble() ?? 0)}"),
                  subtitle: Text(
                      "Date : ${_dateAff(t['date']?.toString() ?? '')}"
                          "${t['enfantAgent'] == true ? '  •  confirmé (administration)' : ''}"),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: "Réimprimer le reçu",
                        icon: const Icon(Icons.print, color: Colors.indigo),
                        onPressed: _occupe ? null : () => _reimprimerTx(t),
                      ),
                      IconButton(
                        tooltip: "Annuler ce paiement",
                        icon: const Icon(Icons.delete_forever,
                            color: Colors.red),
                        onPressed: _occupe ? null : () => _annulerTx(t),
                      ),
                    ],
                  ),
                ),
              ),
          const SizedBox(height: 16),
          const Text("AUTRES FRAIS CONFIRMÉS",
              style: TextStyle(fontWeight: FontWeight.bold, color: _kBrun)),
          const SizedBox(height: 4),
          if (autres.isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text("Aucun autre frais.",
                  style: TextStyle(color: Colors.grey)),
            )
          else
            for (final p in autres)
              Card(
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.request_page, color: _kBrun),
                  title: Text(
                      "${p.autreFraisNom}${p.trancheLibelle.isNotEmpty ? ' — ${p.trancheLibelle}' : ''}"),
                  subtitle: Text(
                      "${_fc(p.montant)}  •  ${p.date.day.toString().padLeft(2, '0')}/${p.date.month.toString().padLeft(2, '0')}/${p.date.year}"),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: "Réimprimer le reçu",
                        icon: const Icon(Icons.print, color: Colors.indigo),
                        onPressed: _occupe ? null : () => _reimprimerAutre(p),
                      ),
                      IconButton(
                        tooltip: "Annuler ce paiement",
                        icon: const Icon(Icons.delete_forever,
                            color: Colors.red),
                        onPressed: _occupe ? null : () => _annulerAutre(p),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
