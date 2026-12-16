part of frais_scolaires;

// ============================================================================
// ⚡ NOUVEAU — CAISSES SÉPARÉES : FRAIS PRINCIPAUX / AUTRES FRAIS / ARGENT
// RETENU
// ----------------------------------------------------------------------------
// La fenêtre « Répartition » gère maintenant trois budgets séparés :
//
//   1. Frais principaux (minerval) : comportement d'origine. Si les montants
//      personnalisés du rapport sont actifs, cette caisse ne compte que les
//      montants du rapport (l'argent retenu va dans la caisse 3).
//
//   2. Autres frais : l'argent des autres frais (Frais de l'État, ...).
//      Rubriques : les administrations des autres frais pour le type qui les
//      possède (comme dans « Administrations & Répartition »), puis un
//      budget par autre type de frais. Si des montants de rapport sont
//      définis pour les autres frais, seuls ces montants y sont comptés.
//
//   3. Argent retenu : la différence entre le montant réellement payé et le
//      montant affiché sur le rapport (minerval + autres frais). Accessible
//      seulement avec le mot de passe du rapport.
//
// Chaque caisse a ses propres dépenses, entrées, historiques, soldes et
// rapports. Une dépense n'est comptée que dans sa caisse.
// ============================================================================

/// Source « minerval » de la caisse Argent retenu.
const String kSourceRetenuMinerval = '__minerval__';

/// Un mouvement d'argent entré dans une caisse (un paiement, ou la part
/// retenue d'un paiement). Sert aux totaux, courbes, journaux et preuves des
/// caisses « Autres frais » et « Argent retenu ».
class MouvementCaisse {
  final String eleveId;
  final String eleveNom;
  final String section;
  final String classe;

  /// Date réelle du paiement (null si inconnue : anciennes données).
  final DateTime? date;

  /// Mois scolaire du mouvement (mois payé pour le minerval, mois de la date
  /// pour les autres frais).
  final String? moisScolaire;

  /// Vrai si le filtre « mois » se fait sur le mois PAYÉ (minerval) ; faux
  /// s'il se fait sur la date du paiement (autres frais).
  final bool parMoisPaye;

  /// Montant compté dans la caisse.
  final double montant;

  /// Montant réellement payé par le parent pour ce paiement.
  final double montantReel;

  /// Libellé du paiement (ex : « Minerval — Octobre », « Frais de l'État
  /// (1/3) »).
  final String libelle;

  /// Clé de la source (type d'autre frais, ou kSourceRetenuMinerval).
  final String source;

  /// Nom lisible de la source.
  final String sourceNom;

  const MouvementCaisse({
    required this.eleveId,
    required this.eleveNom,
    required this.section,
    required this.classe,
    required this.date,
    required this.moisScolaire,
    required this.parMoisPaye,
    required this.montant,
    required this.montantReel,
    required this.libelle,
    required this.source,
    required this.sourceNom,
  });
}

/// Une rubrique (budget) d'une caisse : l'argent de [source] multiplié par
/// [pourcentage] / 100.
class RubriqueCaisse {
  final String nom;
  final double pourcentage;
  final String source;

  const RubriqueCaisse({
    required this.nom,
    required this.pourcentage,
    required this.source,
  });
}

/// Argent retenu d'une source (minerval ou un type d'autre frais).
class SourceArgentRetenu {
  final String source;
  final String nom;
  double reel = 0;
  double rapport = 0;

  /// { section: { classe: [réel, rapport] } }
  final Map<String, Map<String, List<double>>> detail = {};

  SourceArgentRetenu({required this.source, required this.nom});

  double get retenu => reel - rapport;

  void ajouter(String section, String classe, double r, double rap) {
    reel += r;
    rapport += rap;
    final s = detail.putIfAbsent(section.isEmpty ? '-' : section, () => {});
    final c = s.putIfAbsent(classe.isEmpty ? '-' : classe, () => [0.0, 0.0]);
    c[0] += r;
    c[1] += rap;
  }
}

extension FraisScolairesCaisses on FraisScolaires {
  // ==========================================================================
  // OUTILS — MONTANTS DU RAPPORT
  // ==========================================================================

  /// Collecte du minerval par section en montants du rapport.
  Map<String, double> collecteParSectionMontantsRapport(String period,
      {String? mois}) =>
      mois != null
          ? _collecteMoisParSection(mois)
          : _collecteParSectionRapport(period);

  /// Retenues (prélèvements avant répartition) en montants du rapport.
  Map<String, double> retenuesParSectionMontantsRapport(String period,
      {String? mois}) =>
      _retenuesRapportParSection(period, mois: mois);

  /// Total de l'année du minerval compté dans la caisse principale
  /// (montants du rapport si la fonction est active).
  double totalCollecteCaissePrincipale() => rapportPersonnalise.enVigueur
      ? _totalAnneeRapport()
      : getYearTotalCollected();

  /// Total par classe de la caisse principale (montants du rapport si actifs).
  Map<String, double> totalParClasseCaissePrincipale() {
    if (!rapportPersonnalise.enVigueur) return getTotalByClass();
    final totals = <String, double>{};
    for (final e in tousElevesCaisse) {
      final key = "${e.section} - ${e.classe}";
      final double paye =
      months.fold<double>(0.0, (s, m) => s + (e.paid[m] ?? 0.0));
      totals[key] = (totals[key] ?? 0) + _versMontantRapportEleve(e, paye);
    }
    return totals;
  }

  /// Montant réel dû pour un autre frais par un élève de [section] /
  /// [classeNumero] (mêmes règles que getMontantAutreFraisPourEleve).
  double montantReferenceAutreFrais(
      AutreFrais frais, String section, String classeNumero) {
    final key = _classeKey(section, classeNumero);
    if (frais.montantsParClasse.containsKey(key)) {
      return frais.montantsParClasse[key]!;
    }
    if (frais.montantsParSection.containsKey(section)) {
      return frais.montantsParSection[section]!;
    }
    return frais.montant;
  }

  /// Clé du type (groupe) d'un paiement d'autre frais.
  String cleTypePaiementAutreFrais(AutreFraisPaiement p) {
    final f = _trouverAutreFrais(p.autreFraisId);
    return normaliserNomFrais(f?.nom ?? p.autreFraisNom);
  }

  /// ⚡ Montant d'un paiement d'autre frais tel qu'affiché sur le rapport :
  ///   montant affiché = montant réel × montant du rapport / montant dû réel
  /// Retourne le montant réel si rien n'est défini pour ce type / cette
  /// classe, ou si le montant du rapport n'est pas inférieur au montant dû.
  double versMontantRapportAutreFrais(AutreFraisPaiement p, [Eleve? eleve]) {
    if (!rapportPersonnalise.enVigueurAutres) return p.montant;
    if (p.montant == 0) return p.montant;
    final AutreFrais? f = _trouverAutreFrais(p.autreFraisId);
    if (f == null) return p.montant;
    final String section = eleve?.section ?? p.eleveSection;
    final String classe = eleve?.classe ?? p.eleveClasse;
    final String numero =
    classe.trim().isEmpty ? '' : classeNumeroFromFullClasse(classe);
    final double? cible = rapportPersonnalise.montantAutrePour(
        normaliserNomFrais(f.nom), section, numero);
    if (cible == null || cible <= 0) return p.montant;
    final double ref = montantReferenceAutreFrais(f, section, numero);
    if (ref <= 0 || cible >= ref) return p.montant;
    return p.montant * cible / ref;
  }

  /// ⚡ Montant dû d'un autre frais pour un élève, tel qu'affiché sur le
  /// rapport (montant réel si rien n'est défini ou si le montant du rapport
  /// n'est pas inférieur).
  double montantDuRapportAutreFrais(AutreFrais frais, Eleve eleve) {
    final double reel = getMontantAutreFraisPourEleve(frais, eleve);
    if (!rapportPersonnalise.enVigueurAutres) return reel;
    final double? cible = rapportPersonnalise.montantAutrePour(
        normaliserNomFrais(frais.nom),
        eleve.section,
        classeNumeroFromFullClasse(eleve.classe));
    if (cible == null || cible <= 0 || cible >= reel) return reel;
    return cible;
  }

  /// Montants réels possibles d'un type d'autre frais pour une cible
  /// (toute l'école si [section] est null). [min, max] ; [0, 0] si aucun.
  List<double> plageMontantsReelsAutreFrais(String cleType,
      {String? section, String? classeNumero}) {
    double min = double.infinity;
    double max = double.negativeInfinity;
    for (final f in autresFrais) {
      if (normaliserNomFrais(f.nom) != cleType) continue;
      final List<double> valeurs = [];
      if (section == null) {
        valeurs.add(f.montant);
        valeurs.addAll(f.montantsParSection.values);
        valeurs.addAll(f.montantsParClasse.values);
      } else {
        if (f.scope == 'section' && f.section != section) continue;
        if (f.scope == 'classe' &&
            (f.section != section ||
                (classeNumero != null && f.classe != classeNumero))) {
          continue;
        }
        if (classeNumero != null) {
          valeurs.add(montantReferenceAutreFrais(f, section, classeNumero));
        } else {
          valeurs.add(f.montantsParSection[section] ?? f.montant);
          f.montantsParClasse.forEach((k, v) {
            if (k.startsWith('$section|')) valeurs.add(v);
          });
        }
      }
      for (final v in valeurs) {
        if (v < min) min = v;
        if (v > max) max = v;
      }
    }
    if (min == double.infinity) return const [0.0, 0.0];
    return [min, max];
  }

  // ==========================================================================
  // MOUVEMENTS D'ARGENT DES CAISSES « AUTRES FRAIS » ET « ARGENT RETENU »
  // ==========================================================================

  /// Index id -> élève de l'année (même priorité que trouverEleveParId :
  /// élèves actuels, puis historique de l'année, puis élèves supprimés).
  Map<String, Eleve> _indexElevesAnnee() {
    final Map<String, Eleve> index = {};
    void ajouter(Iterable<Eleve> liste) {
      for (final e in liste) {
        if (e.id.isNotEmpty) index[e.id] = e;
      }
    }

    ajouter(elevesSupprimesData.eleves);
    ajouter(history[currentYear]?.eleves ?? const <Eleve>[]);
    ajouter(currentData.eleves);
    return index;
  }

  String _nomEleve(Eleve e) =>
      '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Mouvements d'argent de l'année pour [caisse] (autres frais ou argent
  /// retenu). Liste vide pour la caisse principale (elle garde ses écrans
  /// d'origine).
  List<MouvementCaisse> mouvementsCaisse(String caisse) {
    switch (caisse) {
      case kCaisseAutresFrais:
        return _mouvementsAutresFrais(retenu: false);
      case kCaisseRetenue:
        return [
          ..._mouvementsRetenuMinerval(),
          ..._mouvementsAutresFrais(retenu: true),
        ];
      default:
        return const [];
    }
  }

  List<MouvementCaisse> _mouvementsAutresFrais({required bool retenu}) {
    if (retenu && !rapportPersonnalise.enVigueurAutres) return const [];
    final Map<String, Eleve> index = _indexElevesAnnee();
    Eleve? eleveDe(String id) => index[id];
    final Map<String, String> nomsTypes = {
      for (final g in getAutresFraisGroupes()) g.cle: g.nom,
    };

    final result = <MouvementCaisse>[];
    for (final p
    in paiementsAutresFraisCaisse(getAutresFraisPaiementsForYear())) {
      final Eleve? e = eleveDe(p.eleveId);
      final double rapport = versMontantRapportAutreFrais(p, e);
      final double montant = retenu ? p.montant - rapport : rapport;
      if (retenu && montant.abs() < 0.0001) continue;
      final String cle = cleTypePaiementAutreFrais(p);
      final String tranche = p.trancheLibelle;
      result.add(MouvementCaisse(
        eleveId: p.eleveId,
        eleveNom: e != null ? _nomEleve(e) : nomAffichePaiementAutreFrais(p),
        section: e?.section ?? p.eleveSection,
        classe: e?.classe ?? p.eleveClasse,
        date: p.date,
        moisScolaire: schoolMonthNameForDate(p.date),
        parMoisPaye: false,
        montant: montant,
        montantReel: p.montant,
        libelle: tranche.isEmpty
            ? p.autreFraisNom
            : '${p.autreFraisNom} — $tranche',
        source: cle,
        sourceNom: nomsTypes[cle] ?? p.autreFraisNom.trim(),
      ));
    }
    result.sort((a, b) => (a.date ?? DateTime(2000))
        .compareTo(b.date ?? DateTime(2000)));
    return result;
  }

  /// Part retenue du minerval : pour chaque mois payé, (payé − montant du
  /// rapport), répartie sur les versements de ce mois (pour avoir leurs
  /// dates). La somme donne exactement la « différence accumulée ».
  List<MouvementCaisse> _mouvementsRetenuMinerval() {
    if (!rapportPersonnalise.enVigueur) return const [];
    final result = <MouvementCaisse>[];
    for (final e in tousElevesCaisse) {
      final List<Map<String, dynamic>> versements = _entreesPaiementEleve(e);
      for (final m in months) {
        final double paye = e.paid[m] ?? 0.0;
        if (paye == 0) continue;
        final double rapport = _versMontantRapportEleve(e, paye);
        final double diff = paye - rapport;
        if (diff.abs() < 0.0001) continue;

        final duMois = versements
            .where((t) =>
        t['mois']?.toString() == m &&
            ((t['amount'] as num?)?.toDouble() ?? 0.0) != 0)
            .toList();
        final double somme = duMois.fold(
            0.0, (s, t) => s + ((t['amount'] as num?)?.toDouble() ?? 0.0));

        void ajouter(double part, double reel, DateTime? date) {
          result.add(MouvementCaisse(
            eleveId: e.id,
            eleveNom: _nomEleve(e),
            section: e.section,
            classe: e.classe,
            date: date,
            moisScolaire: m,
            parMoisPaye: true,
            montant: part,
            montantReel: reel,
            libelle: 'Minerval — $m',
            source: kSourceRetenuMinerval,
            sourceNom: 'Minerval',
          ));
        }

        if (duMois.isEmpty || somme.abs() < 0.0001) {
          ajouter(diff, paye, null);
          continue;
        }
        for (final t in duMois) {
          final double a = (t['amount'] as num?)?.toDouble() ?? 0.0;
          final DateTime? d = DateTime.tryParse(t['date']?.toString() ?? '');
          ajouter(diff * a / somme, paye * a / somme, d);
        }
      }
    }
    result.sort((a, b) => (a.date ?? DateTime(2000))
        .compareTo(b.date ?? DateTime(2000)));
    return result;
  }

  /// Vrai si le mouvement appartient à la période ('today', 'month',
  /// 'year'). Pour 'month', [mois] permet de choisir un mois scolaire
  /// précis (sinon : mois en cours, comme les écrans d'origine).
  bool mouvementDansPeriode(MouvementCaisse m, String period, {String? mois}) {
    final now = DateTime.now();
    if (period == 'month' || mois != null) {
      if (m.parMoisPaye) {
        final String? cible = mois ?? currentSchoolMonthName;
        return cible != null && m.moisScolaire == cible;
      }
      final DateTime? d = m.date;
      if (d == null) return false;
      if (mois != null) {
        final rep = _dateRepereMois(mois);
        return d.year == rep.year && d.month == rep.month;
      }
      return d.year == now.year && d.month == now.month;
    }
    if (period == 'today') {
      final DateTime? d = m.date;
      return d != null &&
          d.year == now.year &&
          d.month == now.month &&
          d.day == now.day;
    }
    return true;
  }

  // ==========================================================================
  // RUBRIQUES (BUDGETS) D'UNE CAISSE
  // ==========================================================================

  /// Clé du type d'autre frais qui porte les administrations des autres
  /// frais (même règle que le résumé du promoteur et l'écran Autres Frais).
  String? cleTypeAvecAdministrationsAutresFrais() {
    if (autresFraisAdministrations.isEmpty) return null;
    String cleNom(String s) =>
        normaliserNomFrais(s.replaceAll('’', "'").replaceAll('`', "'"));
    final groupes = getAutresFraisGroupes();
    final String cible = cleNom(kTypeFraisAvecAdministrations);
    for (final g in groupes) {
      if (cleNom(g.nom) == cible) return g.cle;
    }
    if (groupes.length == 1) return groupes.first.cle;
    return null;
  }

  /// Rubriques d'une caisse, dans l'ordre d'affichage (sans « Autre »).
  List<RubriqueCaisse> rubriquesCaisse(String caisse) {
    final result = <RubriqueCaisse>[];
    final Set<String> noms = {};
    void ajouter(String nom, double pct, String source) {
      String n = nom.trim();
      if (n.isEmpty) return;
      if (noms.contains(n)) n = '$n (frais)';
      if (noms.contains(n)) return;
      noms.add(n);
      result.add(RubriqueCaisse(nom: n, pourcentage: pct, source: source));
    }

    switch (caisse) {
      case kCaisseAutresFrais:
        final String? cleAdmins = cleTypeAvecAdministrationsAutresFrais();
        final groupes = getAutresFraisGroupes();
        final Set<String> clesVues = {};
        // D'abord les administrations du type qui les possède, puis un
        // budget par autre type de frais (ordre alphabétique).
        if (cleAdmins != null) {
          clesVues.add(cleAdmins);
          for (final a in autresFraisAdministrations) {
            ajouter(a.nom, a.pourcentage, cleAdmins);
          }
        }
        for (final g in groupes) {
          if (!clesVues.add(g.cle)) continue;
          ajouter(g.nom, 100, g.cle);
        }
        // Types supprimés mais qui ont encore des paiements cette année.
        for (final m in _mouvementsAutresFrais(retenu: false)) {
          if (clesVues.add(m.source)) ajouter(m.sourceNom, 100, m.source);
        }
        break;
      case kCaisseRetenue:
        final Set<String> sources = {};
        if (rapportPersonnalise.enVigueur) {
          ajouter('Minerval — argent retenu', 100, kSourceRetenuMinerval);
          sources.add(kSourceRetenuMinerval);
        }
        if (rapportPersonnalise.enVigueurAutres) {
          final Map<String, String> nomsTypes = {
            for (final g in getAutresFraisGroupes()) g.cle: g.nom,
          };
          rapportPersonnalise.parAutreFrais.forEach((cle, m) {
            if (m.vide || !sources.add(cle)) return;
            ajouter('${nomsTypes[cle] ?? cle} — argent retenu', 100, cle);
          });
        }
        break;
      case kCaissePrincipale:
      default:
        for (final a in config.administrations) {
          ajouter(a.nom, a.pourcentage, '');
        }
    }
    return result;
  }

  /// Noms des rubriques proposées pour une nouvelle dépense / entrée.
  List<String> getRubriquesDisponiblesCaisse(String caisse) {
    if (caisse == kCaissePrincipale) return getRubriquesDisponibles();
    return [
      ...rubriquesCaisse(caisse).map((r) => r.nom),
      kRubriqueAutre,
    ];
  }

  RubriqueCaisse? _rubriqueCaisseParNom(String caisse, String nom) {
    for (final r in rubriquesCaisse(caisse)) {
      if (r.nom == nom.trim()) return r;
    }
    return null;
  }

  // ==========================================================================
  // STATISTIQUES ET SOLDES D'UNE CAISSE
  // ==========================================================================

  /// Statistiques de dépenses d'une caisse pour une période. Pour la caisse
  /// principale : mêmes calculs que le rapport PDF des dépenses.
  DepensePeriodeStats computeDepensesStatsCaisse(
      String caisse,
      String period, {
        String? mois,
        String? sectionFilter,
        String? classFilter,
      }) {
    if (caisse == kCaissePrincipale) {
      if (mois != null) {
        return _computeDepensesStatsMois(mois,
            sectionFilter: sectionFilter, classFilter: classFilter);
      }
      return rapportPersonnalise.enVigueur
          ? _computeDepensesStatsRapport(period,
          sectionFilter: sectionFilter, classFilter: classFilter)
          : computeDepensesStats(period,
          sectionFilter: sectionFilter, classFilter: classFilter);
    }

    final mouvements = mouvementsCaisse(caisse)
        .where((m) => mouvementDansPeriode(m, period, mois: mois))
        .toList();

    final Map<String, double> collecteAll = {};
    final Map<String, double> parSource = {};
    for (final m in mouvements) {
      final String s = m.section.isEmpty ? '-' : m.section;
      collecteAll[s] = (collecteAll[s] ?? 0) + m.montant;
      if (sectionFilter == null || s == sectionFilter) {
        parSource[m.source] = (parSource[m.source] ?? 0) + m.montant;
      }
    }

    final Map<String, RubriqueStat> rub = {};
    for (final r in rubriquesCaisse(caisse)) {
      rub[r.nom] = RubriqueStat(
        rubrique: r.nom,
        pourcentage: r.pourcentage,
        collecte: (parSource[r.source] ?? 0) * r.pourcentage / 100,
      );
    }

    List<Depense> depenses;
    List<Entree> entrees;
    if (mois != null) {
      final repere = _dateRepereMois(mois);
      depenses = depensesDeCaisse(caisse).where((d) {
        final eff = _depenseDateEffective(d);
        return eff.year == repere.year &&
            eff.month == repere.month &&
            _depenseConcerneFiltre(d, sectionFilter, classFilter);
      }).toList()
        ..sort((a, b) => a.date.compareTo(b.date));
      entrees = entreesDeCaisse(caisse).where((e) {
        final eff = _entreeDateEffective(e);
        return eff.year == repere.year &&
            eff.month == repere.month &&
            _entreeConcerneFiltre(e, sectionFilter, classFilter);
      }).toList()
        ..sort((a, b) => a.date.compareTo(b.date));
    } else {
      depenses = getDepensesForPeriod(period,
          sectionFilter: sectionFilter,
          classFilter: classFilter,
          caisse: caisse);
      entrees = getEntreesForPeriod(period,
          sectionFilter: sectionFilter,
          classFilter: classFilter,
          caisse: caisse);
    }

    return _construireStatsDepenses(
      period: mois != null ? 'month' : period,
      collecteAll: collecteAll,
      depenses: depenses,
      sectionFilter: sectionFilter,
      entrees: entrees,
      rubriquesInitiales: rub,
    );
  }

  /// Solde disponible d'une rubrique d'une caisse « Autres frais » ou
  /// « Argent retenu » (année en cours). Null pour la rubrique « Autre » ou
  /// une rubrique inconnue (pas de contrôle de solde).
  double? soldeDisponibleRubriqueCaisse({
    required String caisse,
    required String rubrique,
    required String portee,
    List<String> sections = const [],
  }) {
    final r = _rubriqueCaisseParNom(caisse, rubrique);
    if (r == null) return null;

    double collecte = 0;
    for (final m in mouvementsCaisse(caisse)) {
      if (m.source != r.source) continue;
      if (portee != kDepenseGlobale && !sections.contains(m.section)) continue;
      collecte += m.montant * r.pourcentage / 100;
    }

    double depense = 0;
    for (final d in depensesDeCaisse(caisse)) {
      if (d.rubrique.trim() != r.nom) continue;
      if (portee == kDepenseGlobale) {
        depense += d.montant;
      } else {
        final parts = repartitionDepenseParSection(d);
        for (final s in sections) {
          depense += parts[s] ?? 0;
        }
      }
    }

    double entree = 0;
    for (final e in entreesDeCaisse(caisse)) {
      if (e.annulee || e.rubrique.trim() != r.nom) continue;
      if (portee == kDepenseGlobale) {
        entree += e.montant;
      } else {
        final parts = repartitionEntreeParSection(e);
        for (final s in sections) {
          entree += parts[s] ?? 0;
        }
      }
    }
    return collecte - depense + entree;
  }

  /// Total de l'année de l'argent entré dans une caisse.
  double totalCollecteCaisse(String caisse) {
    if (caisse == kCaissePrincipale) return totalCollecteCaissePrincipale();
    return mouvementsCaisse(caisse).fold(0.0, (s, m) => s + m.montant);
  }

  /// Total de l'année par classe (« Section - Classe ») d'une caisse.
  Map<String, double> totalParClasseCaisse(String caisse) {
    if (caisse == kCaissePrincipale) return totalParClasseCaissePrincipale();
    final totals = <String, double>{};
    for (final m in mouvementsCaisse(caisse)) {
      final key = "${m.section.isEmpty ? '-' : m.section} - "
          "${m.classe.isEmpty ? '-' : m.classe}";
      totals[key] = (totals[key] ?? 0) + m.montant;
    }
    return totals;
  }

  /// Argent entré mois par mois (mois scolaires) dans une caisse, avec
  /// filtres facultatifs. Les mouvements sans mois connu sont ignorés.
  List<double> evolutionMensuelleCaisse(String caisse,
      {String? section, String? classe}) {
    final valeurs = List<double>.filled(months.length, 0.0);
    for (final m in mouvementsCaisse(caisse)) {
      if (section != null && m.section != section) continue;
      if (classe != null && m.classe != classe) continue;
      final int i = m.moisScolaire == null ? -1 : months.indexOf(m.moisScolaire!);
      if (i >= 0) valeurs[i] += m.montant;
    }
    return valeurs;
  }

  // ==========================================================================
  // ARGENT RETENU — RÉSUMÉ PAR SOURCE, SECTION ET CLASSE
  // ==========================================================================

  /// Argent retenu de l'année, source par source (minerval puis chaque type
  /// d'autre frais ayant des montants de rapport), avec le détail par
  /// section et par classe. Les sources sans argent retenu sont omises.
  List<SourceArgentRetenu> resumeArgentRetenu() {
    final result = <SourceArgentRetenu>[];

    if (rapportPersonnalise.enVigueur) {
      final src = SourceArgentRetenu(
          source: kSourceRetenuMinerval, nom: 'Minerval (frais principaux)');
      for (final e in tousElevesCaisse) {
        final double paye =
        months.fold<double>(0.0, (s, m) => s + (e.paid[m] ?? 0.0));
        if (paye == 0) continue;
        src.ajouter(e.section, e.classe, paye, _versMontantRapportEleve(e, paye));
      }
      if (src.retenu.abs() >= 0.5) result.add(src);
    }

    if (rapportPersonnalise.enVigueurAutres) {
      final Map<String, String> nomsTypes = {
        for (final g in getAutresFraisGroupes()) g.cle: g.nom,
      };
      final Map<String, SourceArgentRetenu> parType = {};
      final Map<String, Eleve> index = _indexElevesAnnee();
      for (final p
      in paiementsAutresFraisCaisse(getAutresFraisPaiementsForYear())) {
        final Eleve? e = index[p.eleveId];
        final double rap = versMontantRapportAutreFrais(p, e);
        if ((p.montant - rap).abs() < 0.0001) continue;
        final String cle = cleTypePaiementAutreFrais(p);
        final src = parType.putIfAbsent(
            cle,
                () => SourceArgentRetenu(
                source: cle, nom: nomsTypes[cle] ?? p.autreFraisNom.trim()));
        src.ajouter(e?.section ?? p.eleveSection, e?.classe ?? p.eleveClasse,
            p.montant, rap);
      }
      final cles = parType.keys.toList()
        ..sort((a, b) => parType[a]!.nom.compareTo(parType[b]!.nom));
      for (final c in cles) {
        if (parType[c]!.retenu.abs() >= 0.5) result.add(parType[c]!);
      }
    }
    return result;
  }

  // ==========================================================================
  // PDF — RAPPORT DE L'ARGENT RETENU
  // ==========================================================================

  /// Rapport PDF de l'argent retenu : montant réellement payé, montant
  /// affiché sur le rapport et argent retenu, par source, section et classe,
  /// puis les dépenses et entrées de la caisse « Argent retenu » et le reste.
  /// [period] : 'today', 'month' (avec [mois]) ou 'year'.
  Future<Map<String, dynamic>> generateArgentRetenuPdf({
    required String filename,
    String period = 'year',
    String? mois,
    String? city,
  }) async {
    await rapportPersonnalise.charger();
    if (!rapportPersonnalise.unMontantEnVigueur &&
        depensesDeCaisse(kCaisseRetenue).isEmpty &&
        entreesDeCaisse(kCaisseRetenue).isEmpty) {
      return {
        'success': false,
        'empty': true,
        'error': "Aucun montant personnalisé n'est actif : il n'y a pas "
            "d'argent retenu.",
      };
    }

    final String? moisSel = (period == 'month' &&
        mois != null &&
        months.contains(mois))
        ? mois
        : null;
    final String periodeCalc =
    moisSel != null ? 'month' : (period == 'today' ? 'today' : 'year');

    // Détail réel / rapport / retenu sur la période, par source.
    final Map<String, SourceArgentRetenu> parSource = {};
    for (final m in mouvementsCaisse(kCaisseRetenue)) {
      if (!mouvementDansPeriode(m, periodeCalc, mois: moisSel)) continue;
      final src = parSource.putIfAbsent(
          m.source,
              () => SourceArgentRetenu(
              source: m.source,
              nom: m.source == kSourceRetenuMinerval
                  ? 'Minerval (frais principaux)'
                  : m.sourceNom));
      src.ajouter(m.section, m.classe, m.montantReel, m.montantReel - m.montant);
    }
    final List<SourceArgentRetenu> sources = [
      if (parSource.containsKey(kSourceRetenuMinerval))
        parSource[kSourceRetenuMinerval]!,
      ...(parSource.values
          .where((s) => s.source != kSourceRetenuMinerval)
          .toList()
        ..sort((a, b) => a.nom.compareTo(b.nom))),
    ];

    final stats = computeDepensesStatsCaisse(kCaisseRetenue, periodeCalc,
        mois: moisSel);

    final String titrePeriode = moisSel != null
        ? _libelleMoisCalendrier(moisSel)
        : (periodeCalc == 'today' ? "AUJOURD'HUI" : 'ANNÉE $currentYear');

    int indexSection(String s) {
      final i = config.sections.indexOf(s);
      return i < 0 ? 1 << 20 : i;
    }

    List<pw.Widget> tableSource(SourceArgentRetenu src) {
      final rows = <List<String>>[];
      final sectionsTriees = src.detail.keys.toList()
        ..sort((a, b) {
          final c = indexSection(a).compareTo(indexSection(b));
          return c != 0 ? c : a.compareTo(b);
        });
      for (final s in sectionsTriees) {
        final classes = src.detail[s]!;
        final nomsClasses = classes.keys.toList()..sort();
        double sr = 0, sp = 0;
        for (final c in nomsClasses) {
          final v = classes[c]!;
          sr += v[0];
          sp += v[1];
          rows.add([
            s,
            c,
            formatMontant(v[0]),
            formatMontant(v[1]),
            formatMontant(v[0] - v[1]),
          ]);
        }
        if (nomsClasses.length > 1) {
          rows.add([
            'Total $s',
            '',
            formatMontant(sr),
            formatMontant(sp),
            formatMontant(sr - sp),
          ]);
        }
      }
      rows.add([
        'TOTAL',
        '',
        formatMontant(src.reel),
        formatMontant(src.rapport),
        formatMontant(src.retenu),
      ]);
      return [
        pw.Text(src.nom,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.TableHelper.fromTextArray(
          headers: const [
            'Section',
            'Classe',
            'Payé réellement (FC)',
            'Sur le rapport (FC)',
            'Argent retenu (FC)',
          ],
          data: rows,
          headerStyle: pw.TextStyle(
              fontSize: 9, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerDecoration:
          const pw.BoxDecoration(color: PdfColors.deepOrange100),
          cellAlignments: {
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
          },
        ),
        pw.SizedBox(height: 12),
      ];
    }

    final double totalReel = sources.fold(0.0, (s, x) => s + x.reel);
    final double totalRapport = sources.fold(0.0, (s, x) => s + x.rapport);
    final double totalRetenu = totalReel - totalRapport;

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context context) => [
          ..._buildCenteredReportHeader(
            title: "RAPPORT DE L'ARGENT RETENU — $titrePeriode",
            subtitle: 'Année scolaire $currentYear',
          ),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.deepOrange50,
              border: pw.Border.all(color: PdfColors.deepOrange200, width: 0.8),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
            ),
            child: pw.Column(children: [
              _pdfLigneMontant("Payé réellement par les parents", totalReel,
                  PdfColors.green800),
              _pdfLigneMontant("Affiché sur les rapports", totalRapport,
                  PdfColors.blueGrey800),
              _pdfLigneMontant("Argent retenu", totalRetenu,
                  PdfColors.deepOrange900,
                  gras: true),
              _pdfLigneMontant("Dépenses de l'argent retenu",
                  stats.totalDepenses, PdfColors.red800),
              if (stats.totalEntrees > 0.0001)
                _pdfLigneMontant("Entrées d'argent", stats.totalEntrees,
                    PdfColors.green800),
              pw.Divider(thickness: 0.6),
              _pdfLigneMontant("Reste de l'argent retenu", stats.reste,
                  PdfColors.indigo800,
                  gras: true, fontSize: 12),
            ]),
          ),
          pw.SizedBox(height: 14),
          if (sources.isEmpty)
            pw.Text("Aucun argent retenu sur cette période.",
                style: const pw.TextStyle(fontSize: 11))
          else
            for (final src in sources) ...tableSource(src),
          if (stats.depenses.isNotEmpty || stats.entrees.isNotEmpty)
            ..._buildDepensesPeriodeSection(
              stats,
              titreForce:
              "DÉPENSES DE L'ARGENT RETENU — ${titrePeriode.toUpperCase()}",
            ),
          ..._buildSignatureSection(city),
        ],
      ),
    );
    return await _savePdf(pdf, filename, 'argent_retenu');
  }
  // ==========================================================================
  // PREUVES / JOURNAL DES CAISSES « AUTRES FRAIS » ET « ARGENT RETENU »
  // ==========================================================================

  /// Clé de regroupement d'un mouvement : jour (AAAA-MM-JJ) ou mois scolaire.
  String cleGroupeMouvement(MouvementCaisse m, bool parJour) {
    if (parJour) {
      final d = m.date;
      if (d == null) return '';
      String two(int n) => n.toString().padLeft(2, '0');
      return '${d.year}-${two(d.month)}-${two(d.day)}';
    }
    return m.moisScolaire ?? '';
  }

  /// Libellé d'un groupe (jour ou mois).
  String libelleGroupeMouvement(String cle, bool parJour) {
    if (cle.isEmpty) return parJour ? 'Date inconnue' : 'Mois inconnu';
    if (!parJour) return cle;
    final d = DateTime.tryParse(cle);
    if (d == null) return cle;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${FraisScolairesRapports._joursSemaine[d.weekday - 1]} '
        '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  /// Mouvements filtrés et regroupés (ordre : jours croissants, ou mois
  /// scolaires dans l'ordre de l'année ; « inconnu » à la fin).
  Map<String, List<MouvementCaisse>> mouvementsCaisseGroupes(
      String caisse, {
        required bool parJour,
        String period = 'year',
        String? mois,
        String? section,
        String? classe,
        String? source,
      }) {
    final Map<String, List<MouvementCaisse>> groupes = {};
    for (final m in mouvementsCaisse(caisse)) {
      if (!mouvementDansPeriode(m, period, mois: mois)) continue;
      if (section != null && m.section != section) continue;
      if (classe != null && m.classe != classe) continue;
      if (source != null && m.source != source) continue;
      groupes.putIfAbsent(cleGroupeMouvement(m, parJour), () => []).add(m);
    }
    final cles = groupes.keys.toList();
    int rang(String c) {
      if (c.isEmpty) return 1 << 30;
      if (parJour) return 0;
      final i = months.indexOf(c);
      return i < 0 ? 1 << 20 : i;
    }

    cles.sort((a, b) {
      final r = rang(a).compareTo(rang(b));
      return r != 0 ? r : a.compareTo(b);
    });
    return {
      for (final c in cles)
        c: groupes[c]!
          ..sort((a, b) {
            final x = (a.date ?? DateTime(2000)).compareTo(b.date ?? DateTime(2000));
            return x != 0 ? x : a.eleveNom.compareTo(b.eleveNom);
          }),
    };
  }

  /// PDF des preuves (par mois) ou du journal (par jour) d'une caisse.
  Future<Map<String, dynamic>> generateMouvementsCaissePdf({
    required String filename,
    required String caisse,
    required bool parJour,
    String period = 'year',
    String? mois,
    String? section,
    String? classe,
    String? source,
    String? city,
  }) async {
    await rapportPersonnalise.charger();
    final groupes = mouvementsCaisseGroupes(caisse,
        parJour: parJour,
        period: period,
        mois: mois,
        section: section,
        classe: classe,
        source: source);
    if (groupes.isEmpty) {
      return {
        'success': false,
        'empty': true,
        'error': 'Aucun paiement pour ce choix.',
      };
    }
    final bool retenu = caisse == kCaisseRetenue;
    final String quoi = parJour
        ? 'JOURNAL (ARGENT REÇU JOUR PAR JOUR)'
        : 'PREUVES DE PAIEMENT (MOIS PAR MOIS)';
    final String periodeTxt = mois != null
        ? _libelleMoisCalendrier(mois)
        : (period == 'today'
        ? "Aujourd'hui"
        : period == 'month'
        ? 'Ce mois'
        : 'Année $currentYear');
    final filtres = <String>[
      periodeTxt,
      if (section != null) 'Section : $section',
      if (classe != null) 'Classe : $classe',
    ];

    String two(int n) => n.toString().padLeft(2, '0');
    String dateTxt(DateTime? d) => d == null
        ? '-'
        : '${two(d.day)}/${two(d.month)}/${d.year}';

    final headers = <String>[
      'N°',
      parJour ? 'Heure' : 'Date',
      'Élève',
      'Section',
      'Classe',
      'Paiement',
      if (retenu) 'Payé (FC)',
      if (retenu) 'Sur le rapport (FC)',
      retenu ? 'Retenu (FC)' : 'Montant (FC)',
    ];
    double totalGeneral = 0;
    double totalReel = 0;
    final List<pw.Widget> contenu = [];
    for (final entry in groupes.entries) {
      final rows = <List<String>>[];
      double sousTotal = 0;
      double sousReel = 0;
      var n = 0;
      for (final m in entry.value) {
        n++;
        sousTotal += m.montant;
        sousReel += m.montantReel;
        rows.add([
          '$n',
          parJour
              ? (m.date == null ||
              (m.date!.hour == 0 && m.date!.minute == 0)
              ? '-'
              : '${two(m.date!.hour)}:${two(m.date!.minute)}')
              : dateTxt(m.date),
          m.eleveNom,
          m.section.isEmpty ? '-' : m.section,
          m.classe.isEmpty ? '-' : m.classe,
          m.libelle,
          if (retenu) formatMontant(m.montantReel),
          if (retenu) formatMontant(m.montantReel - m.montant),
          formatMontant(m.montant),
        ]);
      }
      rows.add([
        '',
        '',
        'SOUS-TOTAL (${entry.value.length} paiement(s))',
        '',
        '',
        '',
        if (retenu) formatMontant(sousReel),
        if (retenu) formatMontant(sousReel - sousTotal),
        formatMontant(sousTotal),
      ]);
      totalGeneral += sousTotal;
      totalReel += sousReel;
      contenu.add(pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        color: PdfColors.indigo50,
        child: pw.Text(libelleGroupeMouvement(entry.key, parJour),
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
      ));
      contenu.add(pw.SizedBox(height: 3));
      contenu.add(pw.TableHelper.fromTextArray(
        headers: headers,
        data: rows,
        headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
        cellStyle: const pw.TextStyle(fontSize: 8.5),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        cellAlignments: {
          for (var i = 6; i < headers.length; i++) i: pw.Alignment.centerRight,
        },
      ));
      contenu.add(pw.SizedBox(height: 10));
    }

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context context) => [
          ..._buildCenteredReportHeader(
            title: '$quoi — ${libelleCaisse(caisse).toUpperCase()}',
            subtitle: filtres.join('  |  '),
          ),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400, width: 0.6),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Column(children: [
              if (retenu)
                _pdfLigneMontant('Payé réellement (paiements concernés)',
                    totalReel, PdfColors.green800),
              if (retenu)
                _pdfLigneMontant('Affiché sur les rapports',
                    totalReel - totalGeneral, PdfColors.blueGrey800),
              _pdfLigneMontant(
                  retenu ? 'Argent retenu' : 'Total reçu', totalGeneral,
                  PdfColors.indigo900,
                  gras: true),
            ]),
          ),
          pw.SizedBox(height: 10),
          ...contenu,
          ..._buildSignatureSection(city),
        ],
      ),
    );
    return await _savePdf(pdf, filename, parJour ? 'journal' : 'preuves');
  }
}
