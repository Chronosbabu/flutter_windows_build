class Eleve {
  String id;
  String nom;
  String postNom;
  String prenom;
  String classe;
  String section;
  Map<String, double> paid = {};
  List<Map<String, dynamic>> transactions = [];

  String pereNom;
  String mereNom;
  String adresse;
  String dateNaissance;
  String? photoBase64;
  Map<String, String> customFields = {};

  double? montantMensuelPersonnalise;

  Map<String, double> exceptionsMoisPersonnalisees = {};

  String? moisDebloque;

  // ⚡ ENFANT D'AGENT — enfant d'un agent de l'école (professeur, personnel…).
  // Ses frais ne passent PAS par la caisse : l'argent est déposé directement
  // à l'administration. L'élève reste dans la liste des élèves, ses reçus
  // sortent normalement et ses parents reçoivent la confirmation, mais son
  // argent n'est compté dans AUCUN total de la caisse ni des rapports
  // généraux (il a son propre rapport). Écrit dans le JSON seulement s'il
  // vaut vrai (anciennes sauvegardes inchangées).
  bool enfantAgent;
  String agentNom;
  String agentFonction;

  // ⚡ ÉLÈVE SORTI — abandon, renvoi, déménagement… L'élève reste dans la
  // liste de sa classe avec la mention « Sorti ». Jusqu'à son dernier mois
  // fréquenté ([sortieDernierMois], nom du mois scolaire) il est compté
  // normalement (effectif, attendu, dette). Après ce mois, il n'est compté
  // QUE pour les mois qu'il avait déjà payés (l'argent reste dans les
  // rapports, avec la mention « Sorti ») ; les autres mois il n'apparaît
  // plus nulle part. Aucun nouveau paiement ne peut être enregistré pour
  // lui tant qu'il n'est pas réintégré. Écrit dans le JSON seulement s'il
  // est sorti (anciennes sauvegardes inchangées).
  bool sorti;
  String sortieMotif;
  String sortieDernierMois;
  String sortieDate;
  String sortieRemarque;

  Eleve({
    required this.id,
    required this.nom,
    required this.postNom,
    required this.prenom,
    required this.classe,
    required this.section,
    this.pereNom = '',
    this.mereNom = '',
    this.adresse = '',
    this.dateNaissance = '',
    this.photoBase64,
    Map<String, String>? customFields,
    this.montantMensuelPersonnalise,
    Map<String, double>? exceptionsMoisPersonnalisees,
    this.moisDebloque,
    this.enfantAgent = false,
    this.agentNom = '',
    this.agentFonction = '',
    this.sorti = false,
    this.sortieMotif = '',
    this.sortieDernierMois = '',
    this.sortieDate = '',
    this.sortieRemarque = '',
  })  : customFields = customFields ?? {},
        exceptionsMoisPersonnalisees = exceptionsMoisPersonnalisees ?? {};

  bool get hasCarteInfo =>
      pereNom.trim().isNotEmpty ||
          mereNom.trim().isNotEmpty ||
          adresse.trim().isNotEmpty ||
          dateNaissance.trim().isNotEmpty ||
          (photoBase64 != null && photoBase64!.isNotEmpty) ||
          customFields.values.any((v) => v.trim().isNotEmpty);

  Map<String, dynamic> toJson() => {
    'id': id,
    'nom': nom,
    'postNom': postNom,
    'prenom': prenom,
    'classe': classe,
    'section': section,
    'paid': paid,
    'transactions': transactions,
    'pereNom': pereNom,
    'mereNom': mereNom,
    'adresse': adresse,
    'dateNaissance': dateNaissance,
    'photoBase64': photoBase64,
    'customFields': customFields,
    'montantMensuelPersonnalise': montantMensuelPersonnalise,
    'exceptionsMoisPersonnalisees': exceptionsMoisPersonnalisees,
    'moisDebloque': moisDebloque,
    if (enfantAgent) 'enfantAgent': true,
    if (agentNom.trim().isNotEmpty) 'agentNom': agentNom,
    if (agentFonction.trim().isNotEmpty) 'agentFonction': agentFonction,
    if (sorti) 'sorti': true,
    if (sorti && sortieMotif.trim().isNotEmpty) 'sortieMotif': sortieMotif,
    if (sorti && sortieDernierMois.trim().isNotEmpty)
      'sortieDernierMois': sortieDernierMois,
    if (sorti && sortieDate.trim().isNotEmpty) 'sortieDate': sortieDate,
    if (sorti && sortieRemarque.trim().isNotEmpty)
      'sortieRemarque': sortieRemarque,
  };

  /// Texte court du motif de sortie (« abandon », « renvoi »…).
  String get libelleSortie {
    final m = sortieMotif.trim();
    return m.isEmpty ? 'sorti' : m.toLowerCase();
  }

  factory Eleve.fromJson(Map<String, dynamic> json) {
    return Eleve(
      id: json['id'] ?? '',
      nom: json['nom'] ?? '',
      postNom: json['postNom'] ?? '',
      prenom: json['prenom'] ?? '',
      classe: json['classe'] ?? '',
      section: json['section'] ?? 'Primaire',
      pereNom: json['pereNom'] ?? '',
      mereNom: json['mereNom'] ?? '',
      adresse: json['adresse'] ?? '',
      dateNaissance: json['dateNaissance'] ?? '',
      photoBase64: json['photoBase64'] as String?,
      customFields: json['customFields'] != null
          ? Map<String, String>.from(json['customFields'] as Map)
          : {},
      montantMensuelPersonnalise:
      (json['montantMensuelPersonnalise'] as num?)?.toDouble(),
      exceptionsMoisPersonnalisees:
      (json['exceptionsMoisPersonnalisees'] as Map? ?? {}).map(
            (key, value) =>
            MapEntry(key.toString(), (value as num).toDouble()),
      ),
      moisDebloque: json['moisDebloque'] as String?,
      enfantAgent: json['enfantAgent'] == true,
      agentNom: json['agentNom']?.toString() ?? '',
      agentFonction: json['agentFonction']?.toString() ?? '',
      sorti: json['sorti'] == true,
      sortieMotif: json['sortieMotif']?.toString() ?? '',
      sortieDernierMois: json['sortieDernierMois']?.toString() ?? '',
      sortieDate: json['sortieDate']?.toString() ?? '',
      sortieRemarque: json['sortieRemarque']?.toString() ?? '',
    )
      ..paid = Map<String, double>.from(json['paid'] ?? {})
      ..transactions = (json['transactions'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
  }
}

class Administration {
  String nom;
  double pourcentage;

  Administration({required this.nom, required this.pourcentage});

  Map<String, dynamic> toJson() => {
    'nom': nom,
    'pourcentage': pourcentage,
  };

  factory Administration.fromJson(Map<String, dynamic> json) {
    return Administration(
      nom: json['nom'] ?? '',
      pourcentage: (json['pourcentage'] ?? 0.0).toDouble(),
    );
  }
}

// ============================================================================
// ⚡ NOUVEAU — RETENUES SUR PAIEMENTS
// ----------------------------------------------------------------------------
// Une "retenue" est une somme qui sort de chaque paiement d'élève AVANT le
// calcul des pourcentages des administrations (ex : construction, frais
// informatiques, examens...). Les noms et les montants sont libres : chaque
// école définit les siens.
// ============================================================================
class RetenueItem {
  String id;
  String nom;
  double montant;

  RetenueItem({
    required this.id,
    required this.nom,
    required this.montant,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'nom': nom,
    'montant': montant,
  };

  factory RetenueItem.fromJson(Map<String, dynamic> json) {
    return RetenueItem(
      id: json['id']?.toString() ?? '',
      nom: json['nom']?.toString() ?? '',
      montant: (json['montant'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class RetenueRegle {
  String id;

  /// '' = toute l'école.
  String section;

  /// '' = toutes les classes de la section (numéro de classe, sans
  /// sous-classe). Ne peut être renseignée que si [section] l'est.
  String classe;

  /// Mois concernés (noms de mois scolaires). Liste vide = tous les mois.
  List<String> mois;

  List<RetenueItem> items;

  bool actif;

  RetenueRegle({
    required this.id,
    this.section = '',
    this.classe = '',
    List<String>? mois,
    List<RetenueItem>? items,
    this.actif = true,
  })  : mois = mois ?? [],
        items = items ?? [];

  double get total => items.fold(0.0, (sum, i) => sum + i.montant);

  Map<String, dynamic> toJson() => {
    'id': id,
    'section': section,
    'classe': classe,
    'mois': mois,
    'items': items.map((i) => i.toJson()).toList(),
    'actif': actif,
  };

  factory RetenueRegle.fromJson(Map<String, dynamic> json) {
    return RetenueRegle(
      id: json['id']?.toString() ?? '',
      section: json['section']?.toString() ?? '',
      classe: json['classe']?.toString() ?? '',
      mois: (json['mois'] as List? ?? []).map((e) => e.toString()).toList(),
      items: (json['items'] as List? ?? [])
          .map((e) => RetenueItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      actif: json['actif'] != false,
    );
  }
}

class SchoolConfig {
  String schoolName;
  double defaultMonthlyFee;
  List<String> sections = ['Primaire', 'Secondaire'];
  Map<String, double> feesBySection = {};
  Map<String, Map<String, double>> monthlyExceptionsBySection = {};
  List<Administration> administrations = [];

  Map<String, List<String>> classesBySection = {};
  Map<String, List<String>> subClassesByClasse = {};

  Map<String, double> feesByClasse = {};
  Map<String, Map<String, double>> monthlyExceptionsByClasse = {};

  List<String> customFieldQuestions = [];
  Map<String, String> sectionAliases = {};

  // ⚡ NOUVEAU — retenues prélevées avant la répartition par pourcentages.
  List<RetenueRegle> retenues = [];

  SchoolConfig({
    required this.schoolName,
    this.defaultMonthlyFee = 35000,
    List<String>? sections,
    Map<String, double>? feesBySection,
    Map<String, Map<String, double>>? monthlyExceptionsBySection,
    List<Administration>? administrations,
    Map<String, List<String>>? classesBySection,
    Map<String, List<String>>? subClassesByClasse,
    Map<String, double>? feesByClasse,
    Map<String, Map<String, double>>? monthlyExceptionsByClasse,
    List<String>? customFieldQuestions,
    Map<String, String>? sectionAliases,
    List<RetenueRegle>? retenues,
  }) {
    this.sections =
        _dedupeSections(sections ?? ['Primaire', 'Secondaire']);
    this.feesBySection = feesBySection ?? {};
    this.monthlyExceptionsBySection = monthlyExceptionsBySection ?? {};
    this.administrations = administrations ?? [];
    this.classesBySection = classesBySection ?? {};
    this.subClassesByClasse = subClassesByClasse ?? {};
    this.feesByClasse = feesByClasse ?? {};
    this.monthlyExceptionsByClasse = monthlyExceptionsByClasse ?? {};
    this.customFieldQuestions = customFieldQuestions ?? [];
    this.sectionAliases = sectionAliases ?? {};
    this.retenues = retenues ?? [];
  }

  static List<String> _dedupeSections(Iterable<String> sections) {
    final seen = <String>{};
    final result = <String>[];
    for (final s in sections) {
      if (seen.add(s)) result.add(s);
    }
    return result;
  }

  static List<String> defaultClassesForSectionName(String section) {
    final normalized = section.trim().toLowerCase();
    if (normalized.contains('maternelle')) {
      return ['1ère', '2ème', '3ème'];
    } else if (normalized.contains('primaire')) {
      return ['1ère', '2ème', '3ème', '4ème', '5ème', '6ème'];
    } else if (normalized.contains('secondaire')) {
      return ['7ème', '8ème', '1ère', '2ème', '3ème', '4ème'];
    }
    return [];
  }

  Map<String, dynamic> toJson() => {
    'schoolName': schoolName,
    'defaultMonthlyFee': defaultMonthlyFee,
    'sections': sections,
    'feesBySection': feesBySection,
    'monthlyExceptionsBySection': monthlyExceptionsBySection,
    'administrations': administrations.map((a) => a.toJson()).toList(),
    'classesBySection': classesBySection,
    'subClassesByClasse': subClassesByClasse,
    'feesByClasse': feesByClasse,
    'monthlyExceptionsByClasse': monthlyExceptionsByClasse,
    'customFieldQuestions': customFieldQuestions,
    'sectionAliases': sectionAliases,
    'retenues': retenues.map((r) => r.toJson()).toList(),
  };

  factory SchoolConfig.fromJson(Map<String, dynamic> json) {
    return SchoolConfig(
      schoolName: json['schoolName'] ?? "MAPENDO TCC",
      sections: _dedupeSections(
        List<String>.from(json['sections'] ?? ['Primaire', 'Secondaire']),
      ),
      feesBySection: Map<String, double>.from(json['feesBySection'] ?? {}),
      monthlyExceptionsBySection: (json['monthlyExceptionsBySection'] as Map? ?? {}).map(
            (key, value) => MapEntry(key, Map<String, double>.from(value)),
      ),
      administrations: (json['administrations'] as List? ?? [])
          .map((a) => Administration.fromJson(a))
          .toList(),
      classesBySection: (json['classesBySection'] as Map? ?? {}).map(
            (key, value) => MapEntry(
          key as String,
          List<String>.from(value as List? ?? []),
        ),
      ),
      subClassesByClasse: (json['subClassesByClasse'] as Map? ?? {}).map(
            (key, value) => MapEntry(
          key as String,
          List<String>.from(value as List? ?? []),
        ),
      ),
      feesByClasse: Map<String, double>.from(json['feesByClasse'] ?? {}),
      monthlyExceptionsByClasse: (json['monthlyExceptionsByClasse'] as Map? ?? {}).map(
            (key, value) => MapEntry(key as String, Map<String, double>.from(value)),
      ),
      customFieldQuestions:
      List<String>.from(json['customFieldQuestions'] ?? []),
      sectionAliases:
      Map<String, String>.from(json['sectionAliases'] ?? {}),
      retenues: (json['retenues'] as List? ?? [])
          .map((e) => RetenueRegle.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }
}

class SchoolYearData {
  List<Eleve> eleves;

  SchoolYearData({required this.eleves});

  Map<String, dynamic> toJson() => {
    'eleves': eleves.map((e) => e.toJson()).toList(),
  };

  factory SchoolYearData.fromJson(Map<String, dynamic> json) {
    return SchoolYearData(
      eleves: (json['eleves'] as List? ?? [])
          .map((e) => Eleve.fromJson(e))
          .toList(),
    );
  }
}