import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../frais_scolaires.dart';
import 'mot_de_passe_rapport.dart';
import 'repartition_screen.dart';

class ReportGenerationScreen extends StatefulWidget {
  final FraisScolaires fraisScolaires;

  const ReportGenerationScreen({super.key, required this.fraisScolaires});

  @override
  State<ReportGenerationScreen> createState() =>
      _ReportGenerationScreenState();
}

class _ReportGenerationScreenState extends State<ReportGenerationScreen> {
  String reportCategory = "principal";
  String? selectedSection;
  String? selectedClass;
  String reportType = "annual";
  String? selectedAutreFraisGroupeCle;
  // ⚡ NOUVEAU — mois choisi pour le rapport mensuel (null = mois en cours)
  String? selectedMois;
  bool includeDepenses = true;
  // ⚡ Liste nominative des élèves dans le rapport principal : activée par
  // défaut ; désactivée, le tableau « LISTE DES ÉLÈVES » n'apparaît pas.
  bool includeListeEleves = true;
  late final TextEditingController _cityController;
  bool _generating = false;

  // ⚡ NOUVEAU — accès masqué aux montants personnalisés du rapport :
  // 3 appuis rapides sur le titre de la page.
  int _tapsTitre = 0;
  DateTime? _dernierTapTitre;
  bool _dialogRapportPersonnaliseOuvert = false;

  FraisScolaires get fs => widget.fraisScolaires;

  @override
  void initState() {
    super.initState();
    _cityController =
        TextEditingController(text: fs.lastReportCity ?? 'Lubumbashi');
    // Chargement silencieux du réglage (aucun effet visible).
    rapportPersonnalise.charger();
  }

  @override
  void dispose() {
    _cityController.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------------------
  // ⚡ NOUVEAU — ouverture masquée de la fonctionnalité
  // --------------------------------------------------------------------------
  void _onTitreTap() {
    final now = DateTime.now();
    if (_dernierTapTitre == null ||
        now.difference(_dernierTapTitre!) > const Duration(seconds: 2)) {
      _tapsTitre = 0;
    }
    _dernierTapTitre = now;
    _tapsTitre++;
    if (_tapsTitre >= 3) {
      _tapsTitre = 0;
      _dernierTapTitre = null;
      _ouvrirRapportPersonnalise();
    }
  }

  Future<void> _ouvrirRapportPersonnalise() async {
    if (_dialogRapportPersonnaliseOuvert) return;
    _dialogRapportPersonnaliseOuvert = true;
    try {
      await rapportPersonnalise.charger();
      if (!mounted) return;

      final bool? acces = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const MotDePasseRapportDialog(),
      );
      if (acces != true || !mounted) return;

      final bool? enregistre = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _RapportPersonnaliseDialog(fs: fs),
      );
      if (!mounted) return;

      if (enregistre == true) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              rapportPersonnalise.unMontantEnVigueur
                  ? "✅ Montants du rapport enregistrés et activés."
                  : "✅ Enregistré. Les rapports utilisent les montants réels.",
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } finally {
      _dialogRapportPersonnaliseOuvert = false;
    }
  }

  String _libelleGroupe(AutreFraisGroupe g) {
    final String montant = g.montantMin == g.montantMax
        ? "${formatMontant(g.montantMin)} FC"
        : "${formatMontant(g.montantMin)} à ${formatMontant(g.montantMax)} FC";
    final String fusion = g.nombreDeFraisFusionnes > 1
        ? " • ${g.nombreDeFraisFusionnes} configurations fusionnées"
        : "";
    return "${g.nom} — $montant$fusion";
  }

  String _periodeAutresFrais() {
    switch (reportType) {
      case "daily":
        return "today";
      case "monthly":
        return "month";
      default:
        return "year";
    }
  }

  @override
  Widget build(BuildContext context) {
    final signataires = fs.getSignataires();
    final List<AutreFraisGroupe> groupesAutresFrais =
    fs.getAutresFraisGroupes();

    if (selectedAutreFraisGroupeCle != null &&
        !groupesAutresFrais
            .any((g) => g.cle == selectedAutreFraisGroupeCle)) {
      selectedAutreFraisGroupeCle = null;
    }

    return Scaffold(
      appBar: AppBar(
        // ⚡ NOUVEAU — le titre est cliquable (3 appuis) sans rien changer
        // à son apparence.
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTitreTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: Text("Générer un Rapport PDF"),
          ),
        ),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _sectionCard(
            title: "1. Catégorie de rapport",
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: "principal",
                  label: Text("Frais Principal"),
                  icon: Icon(Icons.school),
                ),
                ButtonSegment(
                  value: "autres",
                  label: Text("Autres Frais"),
                  icon: Icon(Icons.receipt_long),
                ),
              ],
              selected: {reportCategory},
              onSelectionChanged: (newSelection) {
                setState(() {
                  reportCategory = newSelection.first;
                  selectedClass = null;
                });
              },
            ),
          ),
          const SizedBox(height: 16),
          _sectionCard(
            title: "2. Type de rapport",
            subtitle: reportCategory == "principal"
                ? "Pour un rapport Mensuel, vous pouvez choisir le mois "
                "en cours ou un mois passé (Septembre, Octobre, ...)."
                : "Journalier : paiements d'aujourd'hui. Mensuel : paiements "
                "du mois choisi (mois en cours ou mois passé). Annuel : tous "
                "les paiements de l'année scolaire.",
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  value: reportType,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: "daily", child: Text("Journalier")),
                    DropdownMenuItem(
                        value: "monthly", child: Text("Mensuel")),
                    DropdownMenuItem(value: "annual", child: Text("Annuel")),
                  ],
                  onChanged: (val) => setState(() => reportType = val!),
                ),
                if (reportType == "monthly") ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    value: selectedMois,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: "Mois du rapport",
                      prefixIcon: Icon(Icons.calendar_month),
                      border: OutlineInputBorder(),
                      contentPadding:
                      EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          fs.currentSchoolMonthName != null
                              ? "Mois en cours (${fs.currentSchoolMonthName})"
                              : "Mois en cours",
                        ),
                      ),
                      ...fs.months.map(
                            (m) => DropdownMenuItem<String?>(
                          value: m,
                          child: Text(m),
                        ),
                      ),
                    ],
                    onChanged: (val) => setState(() => selectedMois = val),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    selectedMois == null
                        ? "Le rapport portera sur le mois en cours."
                        : "Le rapport portera sur le mois de $selectedMois "
                        "(année scolaire ${fs.currentYear}) : élèves, montants, "
                        "répartition par administration et dépenses de ce mois.",
                    style:
                    const TextStyle(fontSize: 12, color: Colors.indigo),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (reportCategory == "autres") ...[
            _sectionCard(
              title: "3. Type de frais additionnel",
              subtitle: "Choisissez un type de frais (ex: Frais de l'État) "
                  "ou tous les types confondus. Les frais portant le même "
                  "nom sont automatiquement fusionnés en un seul type "
                  "dans le rapport.",
              child: groupesAutresFrais.isEmpty
                  ? const Text(
                "Aucun frais additionnel défini. Allez dans Paramètres "
                    "> \"Autres Frais de Paiement\" pour en ajouter.",
                style: TextStyle(color: Colors.red),
              )
                  : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String?>(
                    value: selectedAutreFraisGroupeCle,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    hint: const Text("Tous les types confondus"),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text("Tous les types confondus"),
                      ),
                      ...groupesAutresFrais.map(
                            (g) => DropdownMenuItem<String?>(
                          value: g.cle,
                          child: Text(
                            _libelleGroupe(g),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (val) => setState(
                            () => selectedAutreFraisGroupeCle = val),
                  ),
                  if (selectedAutreFraisGroupeCle != null) ...[
                    const SizedBox(height: 8),
                    Builder(builder: (_) {
                      final g = groupesAutresFrais.firstWhere(
                              (x) => x.cle == selectedAutreFraisGroupeCle);
                      return Text(
                        g.nombreDeFraisFusionnes > 1
                            ? "Ce rapport fusionnera "
                            "${g.nombreDeFraisFusionnes} configurations "
                            "portant le nom \"${g.nom}\" en un seul type "
                            "de frais. Les sections/classes pour "
                            "lesquelles ce frais n'a pas été défini "
                            "n'apparaîtront simplement pas."
                            : "Un seul frais porte le nom \"${g.nom}\".",
                        style: const TextStyle(
                            fontSize: 12, color: Colors.indigo),
                      );
                    }),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (reportCategory == "principal") ...[
            _sectionCard(
              title: "3. Contenu du rapport",
              subtitle: "${includeDepenses ? "La partie \"Dépenses\" (avec répartition par rubrique et "
                  "par section) sera incluse dans le PDF. Pour un rapport "
                  "mensuel d'un mois choisi, seules les dépenses de ce mois "
                  "sont affichées." : "Aucune information sur les dépenses n'apparaîtra dans "
                  "le PDF."}\n"
                  "${includeListeEleves ? "La liste des élèves (nom par nom) sera incluse dans le PDF." : "La liste des élèves n'apparaîtra pas dans le PDF : seuls "
                  "les effectifs, les totaux et les répartitions y "
                  "figureront."}",
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: includeDepenses,
                    onChanged: (val) => setState(() => includeDepenses = val),
                    title: const Text("Inclure la partie \"Dépenses\""),
                    secondary: Icon(
                      includeDepenses
                          ? Icons.checklist_rtl
                          : Icons.checklist_rtl_outlined,
                      color: includeDepenses ? Colors.indigo : Colors.grey,
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: includeListeEleves,
                    onChanged: (val) =>
                        setState(() => includeListeEleves = val),
                    title: const Text("Inclure la liste des élèves"),
                    secondary: Icon(
                      includeListeEleves
                          ? Icons.people
                          : Icons.people_outline,
                      color:
                      includeListeEleves ? Colors.indigo : Colors.grey,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          _sectionCard(
            title: "4. Filtres (optionnel)",
            subtitle: "Limitez le rapport à une section et/ou une classe, "
                "ou laissez sur \"Toutes\" pour couvrir toute l'école.",
            child: Column(
              children: [
                DropdownButtonFormField<String?>(
                  value: selectedSection,
                  decoration: const InputDecoration(
                    labelText: "Section",
                    border: OutlineInputBorder(),
                    contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  hint: const Text("Toutes les sections"),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text("Toutes les sections")),
                    ...fs.config.sections.map(
                          (s) => DropdownMenuItem(value: s, child: Text(s)),
                    ),
                  ],
                  onChanged: (val) => setState(() {
                    selectedSection = val;
                    selectedClass = null;
                  }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  value: selectedClass,
                  decoration: const InputDecoration(
                    labelText: "Classe",
                    border: OutlineInputBorder(),
                    contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  hint: const Text("Toutes les classes"),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text("Toutes les classes")),
                    ..._classesForCurrentSectionFilter().map(
                          (c) => DropdownMenuItem(value: c, child: Text(c)),
                    ),
                  ],
                  onChanged: (val) => setState(() => selectedClass = val),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _sectionCard(
            title: "5. Ville (pour la mention \"Fait à ..., le ...\")",
            subtitle: "Cette ville apparaîtra juste au-dessus des "
                "signatures, en bas du rapport (Frais Principal ou "
                "Autres Frais).",
            child: TextField(
              controller: _cityController,
              decoration: const InputDecoration(
                labelText: "Ville",
                hintText: "Ex: Lubumbashi",
                prefixIcon: Icon(Icons.location_city),
                border: OutlineInputBorder(),
                contentPadding:
                EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              textCapitalization: TextCapitalization.words,
            ),
          ),
          const SizedBox(height: 16),
          _sectionCard(
            title: "6. Signataires (optionnel)",
            subtitle: "Ces personnes apparaîtront en bas du rapport "
                "(Frais Principal ou Autres Frais), avec un espace pour signer.",
            child: Column(
              children: [
                if (signataires.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      "Aucun signataire configuré.",
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: signataires.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final s = signataires[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          s.nom,
                          style:
                          const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(s.fonction),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit,
                                  color: Colors.indigo),
                              onPressed: () => _showSignataireDialog(
                                idToEdit: s.id,
                                initialNom: s.nom,
                                initialFonction: s.fonction,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete,
                                  color: Colors.red),
                              onPressed: () =>
                                  _confirmDeleteSignataire(s.id, s.nom),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _showSignataireDialog(),
                    icon: const Icon(Icons.person_add_alt_1),
                    label: const Text("Ajouter un signataire"),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _generating ? null : _generateReport,
              icon: _generating
                  ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
                  : const Icon(Icons.picture_as_pdf),
              label: Text(_generating ? "Génération..." : "Générer le PDF"),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo,
                foregroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  List<String> _classesForCurrentSectionFilter() {
    final classes = fs.currentData.eleves
        .where(
            (e) => selectedSection == null || e.section == selectedSection)
        .map((e) => e.classe)
        .toSet()
        .toList();
    classes.sort();
    return classes;
  }

  Widget _sectionCard({
    required String title,
    String? subtitle,
    required Widget child,
  }) {
    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  void _showSignataireDialog({
    String? idToEdit,
    String initialNom = '',
    String initialFonction = '',
  }) {
    final nomController = TextEditingController(text: initialNom);
    final fonctionController = TextEditingController(text: initialFonction);
    final isEditing = idToEdit != null;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            isEditing ? "Modifier le signataire" : "Ajouter un signataire"),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nomController,
                decoration: const InputDecoration(
                  labelText: "Nom complet",
                  hintText: "Ex: Jean Kalala Mbuyi",
                  border: OutlineInputBorder(),
                ),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: fonctionController,
                decoration: const InputDecoration(
                  labelText: "Fonction",
                  hintText: "Ex: Le Chef d'Établissement",
                  border: OutlineInputBorder(),
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    "Le Chef d'Établissement",
                    "Le Préfet des Études",
                    "Le Directeur",
                    "Le Caissier",
                    "Le Comptable",
                    "Le Secrétaire",
                  ].map((suggestion) {
                    return ActionChip(
                      label: Text(suggestion,
                          style: const TextStyle(fontSize: 11)),
                      onPressed: () => fonctionController.text = suggestion,
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Annuler"),
          ),
          ElevatedButton(
            onPressed: () async {
              final nom = nomController.text.trim();
              final fonction = fonctionController.text.trim();
              if (nom.isEmpty || fonction.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text("Le nom et la fonction sont obligatoires."),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }
              if (isEditing) {
                await fs.updateSignataire(idToEdit, nom: nom, fonction: fonction);
              } else {
                await fs.addSignataire(nom: nom, fonction: fonction);
              }
              if (mounted) {
                Navigator.pop(ctx);
                setState(() {});
              }
            },
            child: const Text("Enregistrer"),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteSignataire(String id, String nom) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Supprimer le signataire"),
        content: Text(
            "Voulez-vous vraiment supprimer \"$nom\" de la liste des signataires ?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Annuler"),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              await fs.deleteSignataire(id);
              if (mounted) {
                Navigator.pop(ctx);
                setState(() {});
              }
            },
            child:
            const Text("Supprimer", style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _generateReport() async {
    setState(() => _generating = true);

    final String? city =
    _cityController.text.trim().isEmpty ? null : _cityController.text.trim();
    await fs.setLastReportCity(_cityController.text);

    final String dateJour = DateTime.now().toString().split(' ')[0];

    // ⚡ NOUVEAU — le mois choisi ne s'applique qu'au rapport mensuel.
    final String? moisChoisi =
    reportType == "monthly" ? selectedMois : null;
    final String suffixeMois = moisChoisi != null ? "_$moisChoisi" : "";

    final Map<String, dynamic> result;
    if (reportCategory == "principal") {
      final filename = "Rapport_$reportType$suffixeMois" "_$dateJour";
      result = await fs.generatePdf(
        filename: filename,
        reportType: reportType,
        sectionFilter: selectedSection,
        classFilter: selectedClass,
        city: city,
        includeDepenses: includeDepenses,
        includeListeEleves: includeListeEleves,
        mois: moisChoisi,
      );
    } else {
      final filename =
          "Rapport_AutresFrais_$reportType$suffixeMois" "_$dateJour";
      result = await fs.generateAutresFraisPdf(
        filename: filename,
        autreFraisGroupeCle: selectedAutreFraisGroupeCle,
        sectionFilter: selectedSection,
        classFilter: selectedClass,
        city: city,
        periode: _periodeAutresFrais(),
        mois: moisChoisi,
      );
    }

    if (!mounted) return;
    setState(() => _generating = false);

    if (result['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("✅ Rapport PDF généré : ${result['path']}"),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("❌ Échec : ${result['error']}"),
          backgroundColor: Colors.red,
        ),
      );
    }
  }
}

// ============================================================================
// ⚡ NOUVEAU — BOÎTE DE DIALOGUE « CHANGER LE MOT DE PASSE »
// ============================================================================
// Demande l'ancien mot de passe, puis le nouveau (2 fois). Retourne true si
// le mot de passe a bien été changé.
// ============================================================================
class _ChangerMotDePasseDialog extends StatefulWidget {
  const _ChangerMotDePasseDialog();

  @override
  State<_ChangerMotDePasseDialog> createState() =>
      _ChangerMotDePasseDialogState();
}

class _ChangerMotDePasseDialogState extends State<_ChangerMotDePasseDialog> {
  final TextEditingController _ancienCtrl = TextEditingController();
  final TextEditingController _nouveauCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  bool _masque = true;
  bool _enCours = false;
  String? _erreur;

  @override
  void dispose() {
    _ancienCtrl.dispose();
    _nouveauCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _valider() async {
    if (_enCours) return;
    setState(() {
      _enCours = true;
      _erreur = null;
    });

    final String? erreur = await rapportPersonnalise.changerMotDePasse(
      ancien: _ancienCtrl.text,
      nouveau: _nouveauCtrl.text,
      confirmation: _confirmCtrl.text,
    );

    if (!mounted) return;
    if (erreur == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _enCours = false;
      _erreur = erreur;
    });
  }

  InputDecoration _deco(String label, {bool avecOeil = false}) {
    return InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
      suffixIcon: avecOeil
          ? IconButton(
        icon: Icon(_masque ? Icons.visibility : Icons.visibility_off),
        onPressed: () => setState(() => _masque = !_masque),
      )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.key, color: Colors.indigo),
          SizedBox(width: 8),
          Expanded(child: Text("Changer le mot de passe")),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (rapportPersonnalise.motDePasseParDefaut)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: const Text(
                    "Vous utilisez encore le mot de passe par défaut. "
                        "Choisissez-en un qui vous est propre.",
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              TextField(
                controller: _ancienCtrl,
                obscureText: _masque,
                enableSuggestions: false,
                autocorrect: false,
                decoration: _deco("Ancien mot de passe", avecOeil: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nouveauCtrl,
                obscureText: _masque,
                enableSuggestions: false,
                autocorrect: false,
                decoration: _deco(
                    "Nouveau mot de passe "
                        "(${RapportPersonnalise.longueurMinMotDePasse} caractères min.)"),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _confirmCtrl,
                obscureText: _masque,
                enableSuggestions: false,
                autocorrect: false,
                onSubmitted: (_) => _valider(),
                decoration: _deco("Confirmer le nouveau mot de passe"),
              ),
              if (_erreur != null) ...[
                const SizedBox(height: 10),
                Text(
                  _erreur!,
                  style: const TextStyle(
                      color: Colors.red, fontWeight: FontWeight.bold),
                ),
              ],
              const SizedBox(height: 10),
              const Text(
                "Le mot de passe est enregistré sur cet appareil. Notez-le "
                    "bien : il ne peut pas être récupéré en cas d'oubli.",
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _enCours ? null : () => Navigator.pop(context, false),
          child: const Text("Annuler"),
        ),
        ElevatedButton(
          onPressed: _enCours ? null : _valider,
          child: _enCours
              ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
              : const Text("Changer"),
        ),
      ],
    );
  }
}

// ============================================================================
// ⚡ NOUVEAU — BOÎTE DE DIALOGUE « MONTANTS PERSONNALISÉS DU RAPPORT »
// ============================================================================
// - Interrupteur d'activation.
// - Montant à afficher sur le rapport, par section OU par classe.
// - Un champ laissé vide = montant réel (aucun changement pour cette cible).
// - La classe est prioritaire sur la section.
// - ⚡ Bloc « Différence accumulée » : somme de (montant réel - montant du
//   rapport) sur tous les paiements, par section et par classe.
// - ⚡ Bouton « Changer le mot de passe » (mot de passe propre à l'école).
// Retourne true si l'enregistrement a réussi.
// ============================================================================
class _RapportPersonnaliseDialog extends StatefulWidget {
  final FraisScolaires fs;

  const _RapportPersonnaliseDialog({required this.fs});

  @override
  State<_RapportPersonnaliseDialog> createState() =>
      _RapportPersonnaliseDialogState();
}

class _RapportPersonnaliseDialogState
    extends State<_RapportPersonnaliseDialog> {
  late bool _actif;
  String _mode = 'section';
  String? _erreur;
  bool _enregistrement = false;
  late DifferenceRapport _diff;

  final Map<String, TextEditingController> _ctrlSection = {};
  final Map<String, TextEditingController> _ctrlClasse = {};
  final Map<String, String> _sectionDeCle = {};
  final Map<String, String> _classeDeCle = {};

  // ⚡ NOUVEAU — montants du rapport des AUTRES FRAIS (par type de frais).
  late bool _autresActif;
  late List<AutreFraisGroupe> _types;
  String? _typeChoisi;
  // Clés : type | type\u0001section | type\u0001section|classe
  final Map<String, TextEditingController> _ctrlAutres = {};
  late List<SourceArgentRetenu> _resumeRetenu;
  bool _rapportRetenuEnCours = false;

  static String _cleAutreSection(String type, String section) =>
      '$type\u0001$section';
  static String _cleAutreClasse(String type, String section, String classe) =>
      '$type\u0001${RapportPersonnalise.cleClasse(section, classe)}';

  FraisScolaires get fs => widget.fs;

  String _fmt(double? v) {
    if (v == null) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
  }

  @override
  void initState() {
    super.initState();
    _actif = rapportPersonnalise.actif;
    _diff = fs.differenceAccumuleeRapport();
    _autresActif = rapportPersonnalise.autresActif;
    _types = fs.getAutresFraisGroupes();
    _typeChoisi = _types.isEmpty ? null : _types.first.cle;
    _resumeRetenu = fs.resumeArgentRetenu();
    for (final t in _types) {
      final m = rapportPersonnalise.parAutreFrais[t.cle];
      _ctrlAutres[t.cle] = TextEditingController(text: _fmt(m?.tout));
      for (final section in fs.config.sections) {
        _ctrlAutres[_cleAutreSection(t.cle, section)] =
            TextEditingController(text: _fmt(m?.parSection[section]));
        for (final classe in fs.getClassesForSection(section)) {
          _ctrlAutres[_cleAutreClasse(t.cle, section, classe)] =
              TextEditingController(
                  text: _fmt(m?.parClasse[
                  RapportPersonnalise.cleClasse(section, classe)]));
        }
      }
    }
    for (final section in fs.config.sections) {
      _ctrlSection[section] = TextEditingController(
          text: _fmt(rapportPersonnalise.parSection[section]));
      for (final classe in fs.getClassesForSection(section)) {
        final String cle = RapportPersonnalise.cleClasse(section, classe);
        _sectionDeCle[cle] = section;
        _classeDeCle[cle] = classe;
        _ctrlClasse[cle] = TextEditingController(
            text: _fmt(rapportPersonnalise.parClasse[cle]));
      }
    }
  }

  @override
  void dispose() {
    for (final c in _ctrlSection.values) {
      c.dispose();
    }
    for (final c in _ctrlClasse.values) {
      c.dispose();
    }
    for (final c in _ctrlAutres.values) {
      c.dispose();
    }
    super.dispose();
  }

  double? _valeur(String texte) {
    final String t =
    texte.trim().replaceAll(RegExp(r'\s'), '').replaceAll(',', '.');
    return double.tryParse(t);
  }

  void _toutEffacer() {
    setState(() {
      for (final c in _ctrlSection.values) {
        c.clear();
      }
      for (final c in _ctrlClasse.values) {
        c.clear();
      }
      for (final c in _ctrlAutres.values) {
        c.clear();
      }
      _erreur = null;
    });
  }

  // ⚡ NOUVEAU — ouvre la fenêtre de changement de mot de passe.
  Future<void> _changerMotDePasse() async {
    final bool? change = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ChangerMotDePasseDialog(),
    );
    if (!mounted) return;
    if (change == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("✅ Mot de passe modifié."),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  Future<void> _enregistrer() async {
    final Map<String, double> nouvSection = {};
    final Map<String, double> nouvClasse = {};
    String? erreur;

    for (final entry in _ctrlSection.entries) {
      final String section = entry.key;
      final String texte = entry.value.text.trim();
      if (texte.isEmpty) continue;
      final double? v = _valeur(texte);
      if (v == null || v <= 0) {
        erreur = "Montant invalide pour la section « $section ».";
        break;
      }
      final double ref = fs.montantReferencePourRapport(section);
      if (v > ref + 0.0001) {
        erreur = "Section « $section » : le montant du rapport "
            "(${formatMontant(v)} FC) ne peut pas dépasser le montant réel "
            "(${formatMontant(ref)} FC).";
        break;
      }
      if (v < ref) nouvSection[section] = v;
    }

    if (erreur == null) {
      for (final entry in _ctrlClasse.entries) {
        final String cle = entry.key;
        final String section = _sectionDeCle[cle]!;
        final String classe = _classeDeCle[cle]!;
        final String texte = entry.value.text.trim();
        if (texte.isEmpty) continue;
        final double? v = _valeur(texte);
        if (v == null || v <= 0) {
          erreur = "Montant invalide pour $section › $classe.";
          break;
        }
        final double ref = fs.montantReferencePourRapport(section, classe);
        if (v > ref + 0.0001) {
          erreur = "$section › $classe : le montant du rapport "
              "(${formatMontant(v)} FC) ne peut pas dépasser le montant réel "
              "(${formatMontant(ref)} FC).";
          break;
        }
        if (v < ref) nouvClasse[cle] = v;
      }
    }

    // ⚡ NOUVEAU — montants du rapport des autres frais.
    final Map<String, MontantsRapportAutreFrais> nouvAutres = {};
    if (erreur == null) {
      for (final t in _types) {
        final m = MontantsRapportAutreFrais();
        String? verifier(String texte, String cible, List<double> plage,
            void Function(double) garder) {
          if (texte.trim().isEmpty) return null;
          final double? v = _valeur(texte);
          if (v == null || v <= 0) {
            return "${t.nom} : montant invalide pour $cible.";
          }
          if (plage[1] <= 0) {
            return "${t.nom} : ce frais n'est pas défini pour $cible.";
          }
          if (v > plage[1] + 0.0001) {
            return "${t.nom} › $cible : le montant du rapport "
                "(${formatMontant(v)} FC) ne peut pas dépasser le montant "
                "réel (${formatMontant(plage[1])} FC).";
          }
          if (v < plage[1]) garder(v);
          return null;
        }

        erreur = verifier(
          _ctrlAutres[t.cle]?.text ?? '',
          "toute l'école",
          fs.plageMontantsReelsAutreFrais(t.cle),
              (v) => m.tout = v,
        );
        if (erreur != null) break;
        for (final section in fs.config.sections) {
          erreur = verifier(
            _ctrlAutres[_cleAutreSection(t.cle, section)]?.text ?? '',
            "la section « $section »",
            fs.plageMontantsReelsAutreFrais(t.cle, section: section),
                (v) => m.parSection[section] = v,
          );
          if (erreur != null) break;
          for (final classe in fs.getClassesForSection(section)) {
            erreur = verifier(
              _ctrlAutres[_cleAutreClasse(t.cle, section, classe)]?.text ??
                  '',
              "$section › $classe",
              fs.plageMontantsReelsAutreFrais(t.cle,
                  section: section, classeNumero: classe),
                  (v) => m.parClasse[
              RapportPersonnalise.cleClasse(section, classe)] = v,
            );
            if (erreur != null) break;
          }
          if (erreur != null) break;
        }
        if (erreur != null) break;
        if (!m.vide) nouvAutres[t.cle] = m;
      }
    }

    if (erreur != null) {
      setState(() => _erreur = erreur);
      return;
    }

    setState(() {
      _erreur = null;
      _enregistrement = true;
    });

    final bool ancienActif = rapportPersonnalise.actif;
    final Map<String, double> ancienSection =
    Map<String, double>.from(rapportPersonnalise.parSection);
    final Map<String, double> ancienClasse =
    Map<String, double>.from(rapportPersonnalise.parClasse);
    final bool ancienAutresActif = rapportPersonnalise.autresActif;
    final Map<String, MontantsRapportAutreFrais> ancienAutres =
    Map<String, MontantsRapportAutreFrais>.from(
        rapportPersonnalise.parAutreFrais);

    rapportPersonnalise.actif = _actif;
    rapportPersonnalise.parSection = nouvSection;
    rapportPersonnalise.parClasse = nouvClasse;
    rapportPersonnalise.autresActif = _autresActif;
    // Les montants des types d'autres frais qui n'existent plus sont gardés
    // (ils reprendront effet si le type est recréé avec le même nom).
    final Set<String> clesTypes = _types.map((t) => t.cle).toSet();
    rapportPersonnalise.parAutreFrais = {
      for (final e in ancienAutres.entries)
        if (!clesTypes.contains(e.key)) e.key: e.value,
      ...nouvAutres,
    };

    final bool ok = await rapportPersonnalise.sauvegarder();
    if (!mounted) return;

    if (!ok) {
      rapportPersonnalise.actif = ancienActif;
      rapportPersonnalise.parSection = ancienSection;
      rapportPersonnalise.parClasse = ancienClasse;
      rapportPersonnalise.autresActif = ancienAutresActif;
      rapportPersonnalise.parAutreFrais = ancienAutres;
      setState(() {
        _enregistrement = false;
        _erreur = "Échec de l'enregistrement. Réessayez.";
      });
      return;
    }

    Navigator.pop(context, true);
  }

  Widget _ligne({
    required String libelle,
    required double reel,
    required TextEditingController ctrl,
    String note = '',
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(libelle,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(
                  "Montant réel : ${formatMontant(reel)} FC$note",
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 150,
            child: TextField(
              controller: ctrl,
              keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9., ]')),
              ],
              decoration: const InputDecoration(
                labelText: "Sur le rapport",
                suffixText: "FC",
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _lignesSections() {
    return fs.config.sections.map((s) {
      return _ligne(
        libelle: s,
        reel: fs.montantReferencePourRapport(s),
        ctrl: _ctrlSection[s]!,
        note: fs.sectionAFraisConfigure(s) ? '' : ' (frais non configurés)',
      );
    }).toList();
  }

  List<Widget> _lignesClasses() {
    final widgets = <Widget>[];
    for (final section in fs.config.sections) {
      final classes = fs.getClassesForSection(section);
      if (classes.isEmpty) continue;
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 2),
        child: Text(
          section,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: Colors.indigo,
          ),
        ),
      ));
      for (final classe in classes) {
        final String cle = RapportPersonnalise.cleClasse(section, classe);
        final ctrl = _ctrlClasse[cle];
        if (ctrl == null) continue;
        widgets.add(_ligne(
          libelle: classe,
          reel: fs.montantReferencePourRapport(section, classe),
          ctrl: ctrl,
        ));
      }
    }
    if (widgets.isEmpty) {
      widgets.add(const Text("Aucune classe configurée.",
          style: TextStyle(color: Colors.grey)));
    }
    return widgets;
  }

  // --------------------------------------------------------------------------
  // ⚡ NOUVEAU — bloc « Différence accumulée »
  // --------------------------------------------------------------------------
  Widget _ligneDifference(String libelle, double montant,
      {bool gras = false, double retrait = 0}) {
    return Padding(
      padding: EdgeInsets.only(left: retrait, top: 2, bottom: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              libelle,
              style: TextStyle(
                fontSize: gras ? 13 : 12,
                fontWeight: gras ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          Text(
            "${formatMontant(montant)} FC",
            style: TextStyle(
              fontSize: gras ? 13 : 12,
              fontWeight: gras ? FontWeight.bold : FontWeight.normal,
              color: Colors.deepOrange.shade800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _blocDifference() {
    final List<Widget> lignes = [];

    if (!rapportPersonnalise.enVigueur) {
      lignes.add(const Text(
        "Aucune différence pour le moment : la fonction n'est pas activée "
            "(ou aucun montant n'est enregistré). Activez-la, enregistrez, "
            "puis rouvrez cette fenêtre pour voir la différence.",
        style: TextStyle(fontSize: 12),
      ));
    } else {
      lignes.add(_ligneDifference(
        "TOTAL accumulé (toute l'école)",
        _diff.total,
        gras: true,
      ));
      lignes.add(const Divider(height: 12));

      bool aAuMoinsUneLigne = false;
      final List<String> sectionsOrdonnees = [
        ...fs.config.sections.where((s) => _diff.parSection.containsKey(s)),
        ..._diff.parSection.keys
            .where((s) => !fs.config.sections.contains(s))
            .toList()
          ..sort(),
      ];
      for (final section in sectionsOrdonnees) {
        final double valSection = _diff.parSection[section] ?? 0.0;
        if (valSection.abs() < 0.5) continue;
        aAuMoinsUneLigne = true;
        lignes.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _ligneDifference(section, valSection, gras: true),
        ));
        final classes = _diff.parClasse[section] ?? const <String, double>{};
        final List<String> nomsClasses = classes.keys.toList()..sort();
        for (final classe in nomsClasses) {
          final double v = classes[classe] ?? 0.0;
          if (v.abs() < 0.5) continue;
          lignes.add(_ligneDifference("• $classe", v, retrait: 14));
        }
      }
      if (!aAuMoinsUneLigne) {
        lignes.add(const Text(
          "Aucun paiement concerné pour l'instant.",
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ));
      }
      lignes.add(const SizedBox(height: 6));
      lignes.add(const Text(
        "Différence = montant réel payé − montant affiché sur le rapport, "
            "cumulée sur tous les paiements de l'année (calculée avec les "
            "montants enregistrés).",
        style: TextStyle(fontSize: 11, color: Colors.grey),
      ));
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.deepOrange.shade50,
        border: Border.all(color: Colors.deepOrange.shade200),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Différence accumulée (montant retenu)",
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: Colors.deepOrange.shade900,
            ),
          ),
          const SizedBox(height: 6),
          ...lignes,
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // ⚡ NOUVEAU — AUTRES FRAIS : montants du rapport par type
  // --------------------------------------------------------------------------
  String _plageTexte(List<double> p) {
    if (p[1] <= 0) return "non défini ici";
    if ((p[1] - p[0]).abs() < 0.5) return "${formatMontant(p[0])} FC";
    return "${formatMontant(p[0])} à ${formatMontant(p[1])} FC";
  }

  Widget _ligneAutre({
    required String libelle,
    required List<double> plage,
    required TextEditingController ctrl,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(libelle,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(
                  "Montant réel : ${_plageTexte(plage)}",
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 150,
            child: TextField(
              controller: ctrl,
              enabled: plage[1] > 0,
              keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9., ]')),
              ],
              decoration: const InputDecoration(
                labelText: "Sur le rapport",
                suffixText: "FC",
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _lignesAutres() {
    if (_types.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text(
            "Aucun autre frais configuré (Paramètres > Autres Frais de "
                "Paiement).",
            style: TextStyle(color: Colors.grey),
          ),
        ),
      ];
    }
    final String type = _typeChoisi ?? _types.first.cle;
    final widgets = <Widget>[
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _autresActif,
        onChanged: (v) => setState(() => _autresActif = v),
        title: const Text("Activer les montants des autres frais"),
        subtitle: Text(
          _autresActif
              ? "Les rapports des autres frais afficheront les montants "
              "saisis ci-dessous."
              : "Désactivé : les rapports des autres frais affichent les "
              "montants réels.",
          style: const TextStyle(fontSize: 12),
        ),
      ),
      DropdownButtonFormField<String>(
        key: ValueKey('type_autre_$type'),
        initialValue: type,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: "Type d'autre frais",
          border: OutlineInputBorder(),
          isDense: true,
        ),
        items: _types
            .map((t) => DropdownMenuItem(
            value: t.cle,
            child: Text(t.nom, overflow: TextOverflow.ellipsis)))
            .toList(),
        onChanged: (v) => setState(() => _typeChoisi = v),
      ),
      const SizedBox(height: 6),
      const Text(
        "Priorité : la classe, puis la section, puis toute l'école. Un "
            "champ vide = montant réel. Les paiements partiels et les "
            "tranches sont affichés proportionnellement.",
        style: TextStyle(fontSize: 11, color: Colors.black54),
      ),
      _ligneAutre(
        libelle: "Toute l'école",
        plage: fs.plageMontantsReelsAutreFrais(type),
        ctrl: _ctrlAutres[type]!,
      ),
    ];
    for (final section in fs.config.sections) {
      final plageSection =
      fs.plageMontantsReelsAutreFrais(type, section: section);
      widgets.add(Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 2),
        child: Text(section,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.indigo)),
      ));
      widgets.add(_ligneAutre(
        libelle: "Toute la section",
        plage: plageSection,
        ctrl: _ctrlAutres[_cleAutreSection(type, section)]!,
      ));
      for (final classe in fs.getClassesForSection(section)) {
        final ctrl = _ctrlAutres[_cleAutreClasse(type, section, classe)];
        if (ctrl == null) continue;
        widgets.add(_ligneAutre(
          libelle: classe,
          plage: fs.plageMontantsReelsAutreFrais(type,
              section: section, classeNumero: classe),
          ctrl: ctrl,
        ));
      }
    }
    return widgets;
  }

  // --------------------------------------------------------------------------
  // ⚡ NOUVEAU — ARGENT RETENU : résumé, gestion des dépenses et rapport
  // --------------------------------------------------------------------------
  Future<void> _ouvrirGestionArgentRetenu() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RepartitionScreen(
          fraisScolaires: fs,
          caisseInitiale: kCaisseRetenue,
          argentRetenuDeverrouille: true,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _diff = fs.differenceAccumuleeRapport();
      _resumeRetenu = fs.resumeArgentRetenu();
    });
  }

  Future<void> _rapportArgentRetenu() async {
    if (_rapportRetenuEnCours) return;
    setState(() => _rapportRetenuEnCours = true);
    final String dateJour = DateTime.now().toString().split(' ')[0];
    final result = await fs.generateArgentRetenuPdf(
      filename: "Rapport_ArgentRetenu_annual_$dateJour",
      period: 'year',
      city: fs.lastReportCity,
    );
    if (!mounted) return;
    setState(() => _rapportRetenuEnCours = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result['success'] == true
          ? "✅ Rapport de l'argent retenu généré : ${result['path']}"
          : "❌ ${result['error'] ?? 'Échec'}"),
      backgroundColor: result['success'] == true ? Colors.green : Colors.red,
    ));
  }

  Widget _blocArgentRetenu() {
    final double total = _resumeRetenu.fold(0.0, (a, x) => a + x.retenu);
    final double depenses = fs.getTotalDepensesCaisse(kCaisseRetenue);
    final double entrees = fs.getTotalEntreesCaisse(kCaisseRetenue);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        border: Border.all(color: Colors.amber.shade300),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Argent retenu de l'année (enregistré)",
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Colors.brown.shade800)),
          const SizedBox(height: 6),
          if (_resumeRetenu.isEmpty)
            const Text(
              "Aucun argent retenu pour le moment (aucun montant actif ou "
                  "aucun paiement concerné).",
              style: TextStyle(fontSize: 12),
            )
          else
            ..._resumeRetenu.map((x) => _ligneDifference(x.nom, x.retenu)),
          const Divider(height: 12),
          _ligneDifference("TOTAL retenu", total, gras: true),
          _ligneDifference("Dépenses de l'argent retenu", depenses),
          if (entrees > 0) _ligneDifference("Entrées d'argent", entrees),
          _ligneDifference(
              "Reste de l'argent retenu", total - depenses + entrees,
              gras: true),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton.icon(
                onPressed:
                _enregistrement ? null : _ouvrirGestionArgentRetenu,
                icon: const Icon(Icons.account_balance_wallet, size: 18),
                label: const Text("Dépenses, historique et preuves"),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepOrange,
                  foregroundColor: Colors.white,
                ),
              ),
              OutlinedButton.icon(
                onPressed: _enregistrement || _rapportRetenuEnCours
                    ? null
                    : _rapportArgentRetenu,
                icon: _rapportRetenuEnCours
                    ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.picture_as_pdf, size: 18),
                label: const Text("Rapport de l'argent retenu (année)"),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            "Les chiffres tiennent compte des montants ENREGISTRÉS : après "
                "un changement, enregistrez puis rouvrez cette fenêtre.",
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.tune, color: Colors.indigo),
          SizedBox(width: 8),
          Expanded(child: Text("Montants affichés sur le rapport")),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _actif,
                onChanged: (v) => setState(() => _actif = v),
                title: const Text(
                    "Activer les montants personnalisés (minerval)"),
                subtitle: Text(
                  _actif
                      ? "Les rapports PDF afficheront les montants saisis "
                      "ci-dessous."
                      : "Désactivé : les rapports affichent les montants "
                      "réels (comportement normal).",
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _enregistrement ? null : _changerMotDePasse,
                  icon: const Icon(Icons.key, size: 18),
                  label: const Text("Changer le mot de passe"),
                ),
              ),
              const Divider(),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  "Saisissez le montant mensuel par élève à montrer sur le "
                      "rapport (ex : 60 000 au lieu de 65 000). Les reçus, "
                      "l'historique et toute l'application gardent le montant "
                      "réel. Le montant du rapport doit être inférieur ou "
                      "égal au montant réel. Un champ vide = montant réel. "
                      "Si une section ET une de ses classes sont remplies, "
                      "la classe est prioritaire. Les paiements partiels "
                      "sont affichés proportionnellement.",
                  style: TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),
              _blocDifference(),
              const SizedBox(height: 12),
              _blocArgentRetenu(),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'section',
                    label: Text("Minerval : section"),
                    icon: Icon(Icons.account_tree),
                  ),
                  ButtonSegment(
                    value: 'classe',
                    label: Text("Minerval : classe"),
                    icon: Icon(Icons.class_),
                  ),
                  ButtonSegment(
                    value: 'autres',
                    label: Text("Autres frais"),
                    icon: Icon(Icons.receipt_long),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: 8),
              if (_mode == 'section') ..._lignesSections(),
              if (_mode == 'classe') ..._lignesClasses(),
              if (_mode == 'autres') ..._lignesAutres(),
              if (_erreur != null) ...[
                const SizedBox(height: 12),
                Text(
                  _erreur!,
                  style: const TextStyle(
                      color: Colors.red, fontWeight: FontWeight.bold),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _enregistrement ? null : _toutEffacer,
          child: const Text("Tout effacer"),
        ),
        TextButton(
          onPressed:
          _enregistrement ? null : () => Navigator.pop(context, false),
          child: const Text("Annuler"),
        ),
        ElevatedButton(
          onPressed: _enregistrement ? null : _enregistrer,
          child: _enregistrement
              ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
              : const Text("Enregistrer"),
        ),
      ],
    );
  }
}