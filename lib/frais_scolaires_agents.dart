part of frais_scolaires;

// ============================================================================
// ⚡ ENFANTS DES AGENTS DE L'ÉCOLE (professeurs, personnel…)
// ----------------------------------------------------------------------------
// Leur argent n'est PAS versé à la caisse : il est déposé directement à
// l'administration. L'école CONFIRME dans le logiciel qu'un mois (ou un autre
// frais) est payé ; à la confirmation :
//   • le reçu sort normalement (même modèle que les autres élèves) ;
//   • le parent reçoit la confirmation dans l'application des parents ;
//   • l'argent n'entre dans AUCUN total de la caisse, des rapports généraux,
//     de la répartition, des retenues, des listes d'ordre ni des montants
//     attendus (voir elevesCaisse / paiementsAutresFraisCaisse).
// L'école peut annuler un paiement directement, sans autorisation.
// Ils ont leurs propres listes et rapports (ce fichier).
// ============================================================================

/// Filtre des listes et rapports des enfants d'agents.
enum FiltreOrdreAgents { tous, enOrdre, pasEnOrdre }

String libelleFiltreOrdreAgents(FiltreOrdreAgents f) {
  switch (f) {
    case FiltreOrdreAgents.enOrdre:
      return "En ordre";
    case FiltreOrdreAgents.pasEnOrdre:
      return "Pas en ordre";
    case FiltreOrdreAgents.tous:
      return "Tous";
  }
}

/// Situation d'un enfant d'agent sur une liste de mois.
class SituationEnfantAgent {
  final Eleve eleve;
  final List<String> mois;
  final double requis;
  final double paye;
  final List<String> moisPayes;
  final List<String> moisPartiels;
  final List<String> moisNonPayes;
  // Autres frais : total confirmé (année en cours).
  final double autresFraisPayes;

  const SituationEnfantAgent({
    required this.eleve,
    required this.mois,
    required this.requis,
    required this.paye,
    required this.moisPayes,
    required this.moisPartiels,
    required this.moisNonPayes,
    required this.autresFraisPayes,
  });

  double get reste => requis - paye > 0.5 ? requis - paye : 0.0;
  bool get enOrdre => moisNonPayes.isEmpty && moisPartiels.isEmpty;
}

extension FraisScolairesAgents on FraisScolaires {
  // --------------------------------------------------------------------------
  // MARQUER / RETIRER UN ENFANT D'AGENT
  // --------------------------------------------------------------------------

  /// Marque (ou retire) un élève comme enfant d'agent. L'argent déjà payé
  /// suit la marque : il sort des totaux de la caisse quand l'élève devient
  /// enfant d'agent, et y revient s'il est retiré de la liste.
  Future<void> definirEnfantAgent(
      Eleve eleve, {
        required bool actif,
        String agentNom = '',
        String agentFonction = '',
      }) async {
    final bool avant = eleve.enfantAgent;
    eleve.enfantAgent = actif;
    eleve.agentNom = actif ? agentNom.trim() : '';
    eleve.agentFonction = actif ? agentFonction.trim() : '';
    if (avant != actif) {
      adminAuditLog.add(AdminAuditLog(
        id: 'AUD${DateTime.now().microsecondsSinceEpoch}',
        action: actif ? 'enfant_agent_ajoute' : 'enfant_agent_retire',
        eleveId: eleve.id,
        eleveNomComplet: '${eleve.nom} ${eleve.postNom} ${eleve.prenom}',
        classe: eleve.classe,
        mois: actif
            ? 'Enfant d\'agent : ${eleve.agentNom}'
            : 'Retiré des enfants d\'agents',
        montantAvant: getStudentTotalPaid(eleve),
        montantApres: getStudentTotalPaid(eleve),
      ));
    }
    await saveData();
    unawaited(ParentSyncService.instance.markDirty(eleve));
  }

  // --------------------------------------------------------------------------
  // CONFIRMER DES PAIEMENTS (scolarité)
  // --------------------------------------------------------------------------

  String _dateIsoAgent(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
          '${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';

  /// Reste à payer pour un mois (0 si soldé ou gratuit).
  double resteMoisEnfantAgent(Eleve eleve, String mois) {
    final double r =
        getRequiredForMonthForEleve(eleve, mois) - (eleve.paid[mois] ?? 0);
    return r > 0.5 ? r : 0.0;
  }

  /// Mois de l'année dont il reste quelque chose à payer.
  List<String> moisNonSoldesEnfantAgent(Eleve eleve) =>
      months.where((m) => resteMoisEnfantAgent(eleve, m) > 0).toList();

  /// Confirme que les mois choisis sont ENTIÈREMENT payés (argent déposé à
  /// l'administration). Crée un paiement par mois, pour le reste du mois.
  /// Ne sauvegarde pas l'impression : voir [finaliserConfirmationAgent].
  Future<List<Map<String, dynamic>>> confirmerMoisEnfantAgent(
      Eleve eleve,
      List<String> moisChoisis, {
        DateTime? date,
      }) async {
    final String jour = _dateIsoAgent(date ?? DateTime.now());
    final tries = trierMoisScolaires(moisChoisis);
    final List<Map<String, dynamic>> nouvelles = [];
    for (final m in tries) {
      final double reste = resteMoisEnfantAgent(eleve, m);
      if (reste <= 0) continue;
      eleve.paid[m] = (eleve.paid[m] ?? 0) + reste;
      final t = <String, dynamic>{
        'id': 'TX${DateTime.now().microsecondsSinceEpoch}_${nouvelles.length}_a',
        'date': jour,
        'mois': m,
        'amount': reste,
        'enfantAgent': true,
      };
      eleve.transactions.add(t);
      nouvelles.add(t);
    }
    if (nouvelles.isNotEmpty) {
      if (eleve.moisDebloque != null &&
          resteMoisEnfantAgent(eleve, eleve.moisDebloque!) <= 0) {
        eleve.moisDebloque = null;
      }
      await saveData();
      unawaited(ParentSyncService.instance.markDirty(eleve));
    }
    return nouvelles;
  }

  /// Confirme un MONTANT (paiement partiel ou de plusieurs mois) : il est
  /// réparti à partir du premier mois non soldé, comme un paiement normal.
  Future<List<Map<String, dynamic>>> confirmerMontantEnfantAgent(
      Eleve eleve,
      double montant, {
        DateTime? date,
      }) async {
    if (montant <= 0) return [];
    final nonSoldes = moisNonSoldesEnfantAgent(eleve);
    final String depart =
    nonSoldes.isNotEmpty ? nonSoldes.first : months.last;
    final nouvelles = handlePayment(eleve, depart, montant);
    final String jour = _dateIsoAgent(date ?? DateTime.now());
    for (final t in nouvelles) {
      t['date'] = jour;
      t['enfantAgent'] = true;
    }
    if (nouvelles.isNotEmpty) {
      if (eleve.moisDebloque != null &&
          resteMoisEnfantAgent(eleve, eleve.moisDebloque!) <= 0) {
        eleve.moisDebloque = null;
      }
      await saveData();
      unawaited(ParentSyncService.instance.markDirty(eleve));
    }
    return nouvelles;
  }

  /// Imprime (ou met en attente) les reçus des paiements confirmés.
  /// Retourne le nombre de reçus imprimés.
  Future<int> imprimerRecusEnfantAgent(
      Eleve eleve, List<Map<String, dynamic>> transactions) async {
    int imprimes = 0;
    for (final t in transactions) {
      final bool ok =
      await printOrQueuePrincipalReceipt(eleve: eleve, transaction: t);
      t['receiptConfirmed'] = ok;
      if (ok) imprimes++;
    }
    if (transactions.isNotEmpty) await saveData();
    return imprimes;
  }

  /// Annule directement un paiement de scolarité d'un enfant d'agent (sans
  /// demande au promoteur : cet argent n'est pas dans la caisse).
  Future<void> annulerPaiementEnfantAgent({
    required Eleve eleve,
    required Map<String, dynamic> transaction,
  }) async {
    await cancelTransaction(eleve: eleve, transaction: transaction);
    unawaited(ParentSyncService.instance.markDirty(eleve));
  }

  // --------------------------------------------------------------------------
  // AUTRES FRAIS
  // --------------------------------------------------------------------------

  /// Autres frais qui concernent cet élève.
  List<AutreFrais> autresFraisPourEnfantAgent(Eleve eleve) =>
      autresFrais.where((f) => autreFraisAppliesToStudent(f, eleve)).toList();

  /// Paiements d'autres frais de cet élève (année en cours), du plus récent
  /// au plus ancien.
  List<AutreFraisPaiement> paiementsAutresFraisEnfantAgent(Eleve eleve) {
    final l = (autresFraisPaiementsByYear[currentYear] ??
        const <AutreFraisPaiement>[])
        .where((p) => p.eleveId == eleve.id)
        .toList();
    l.sort((a, b) => b.date.compareTo(a.date));
    return l;
  }

  double totalAutresFraisEnfantAgent(Eleve eleve) =>
      paiementsAutresFraisEnfantAgent(eleve)
          .fold(0.0, (s, p) => s + p.montant);

  /// Confirme un paiement d'autre frais (tranche suivante, ou montant libre)
  /// et imprime le reçu. Retourne le paiement et si le reçu est sorti.
  Future<({AutreFraisPaiement paiement, bool imprime})>
  confirmerAutreFraisEnfantAgent({
    required Eleve eleve,
    required AutreFrais frais,
    double? montant,
  }) async {
    final paiement = await payAutreFrais(
      frais: frais,
      eleve: eleve,
      enregistrePar: 'Administration (enfant d\'agent)',
      montantSaisi: montant,
    );
    final bool imprime = await printOrQueueAutreFraisReceipt(
        eleve: eleve, frais: frais, paiement: paiement);
    unawaited(ParentSyncService.instance.markDirty(eleve));
    return (paiement: paiement, imprime: imprime);
  }

  /// Réimprime le reçu d'un paiement d'autre frais d'un enfant d'agent
  /// (sans autorisation : cet argent n'est pas dans la caisse).
  Future<bool> reimprimerAutreFraisEnfantAgent({
    required Eleve eleve,
    required AutreFraisPaiement paiement,
  }) async {
    AutreFrais? frais;
    for (final f in autresFrais) {
      if (f.id == paiement.autreFraisId) {
        frais = f;
        break;
      }
    }
    if (frais == null) return false;
    printedReceiptKeys
        .remove('autre_frais|${eleve.id}|${frais.id}|${paiement.id}');
    return printOrQueueAutreFraisReceipt(
        eleve: eleve, frais: frais, paiement: paiement);
  }

  /// Annule directement un paiement d'autre frais d'un enfant d'agent.
  Future<void> annulerAutreFraisEnfantAgent({
    required Eleve eleve,
    required AutreFraisPaiement paiement,
  }) async {
    await annulerPaiementAutreFrais(paiement: paiement, eleve: eleve);
    unawaited(ParentSyncService.instance.markDirty(eleve));
  }

  // --------------------------------------------------------------------------
  // SITUATION / LISTES
  // --------------------------------------------------------------------------

  /// Mois de septembre jusqu'au mois en cours (toute l'année hors période
  /// scolaire).
  List<String> moisJusquAuMoisCourant() {
    final courant = currentSchoolMonthName;
    if (courant == null) return List<String>.from(months);
    final idx = months.indexOf(courant);
    return months.sublist(0, idx + 1);
  }

  SituationEnfantAgent situationEnfantAgent(Eleve e, List<String> mois) {
    final tries = trierMoisScolaires(mois);
    double requis = 0, paye = 0;
    final payes = <String>[], partiels = <String>[], nonPayes = <String>[];
    for (final m in tries) {
      final double r = getRequiredForMonthForEleve(e, m);
      final double p = e.paid[m] ?? 0;
      requis += r;
      paye += p > r ? r : p;
      if (p >= r - 0.5) {
        payes.add(m);
      } else if (p > 0.5) {
        partiels.add(m);
      } else {
        nonPayes.add(m);
      }
    }
    return SituationEnfantAgent(
      eleve: e,
      mois: tries,
      requis: requis,
      paye: paye,
      moisPayes: payes,
      moisPartiels: partiels,
      moisNonPayes: nonPayes,
      autresFraisPayes: totalAutresFraisEnfantAgent(e),
    );
  }

  /// Situations des enfants d'agents, triées par section, classe, nom.
  List<SituationEnfantAgent> situationsEnfantsAgents({
    required List<String> mois,
    FiltreOrdreAgents filtre = FiltreOrdreAgents.tous,
    String? section,
    String? classe,
    String recherche = '',
  }) {
    final q = recherche.toLowerCase().trim();
    final liste = <SituationEnfantAgent>[];
    for (final e in enfantsAgents) {
      if (section != null && e.section != section) continue;
      if (classe != null && e.classe != classe) continue;
      if (q.isNotEmpty) {
        final texte = '${e.nom} ${e.postNom} ${e.prenom} ${e.id} '
            '${e.agentNom} ${e.agentFonction}'
            .toLowerCase();
        if (!texte.contains(q)) continue;
      }
      final s = situationEnfantAgent(e, mois);
      if (filtre == FiltreOrdreAgents.enOrdre && !s.enOrdre) continue;
      if (filtre == FiltreOrdreAgents.pasEnOrdre && s.enOrdre) continue;
      liste.add(s);
    }
    int rang(String sec) {
      final i = config.sections.indexOf(sec);
      return i < 0 ? 1 << 20 : i;
    }
    liste.sort((a, b) {
      final c = rang(a.eleve.section).compareTo(rang(b.eleve.section));
      if (c != 0) return c;
      final c2 = a.eleve.classe.compareTo(b.eleve.classe);
      if (c2 != 0) return c2;
      return '${a.eleve.nom} ${a.eleve.postNom} ${a.eleve.prenom}'
          .toLowerCase()
          .compareTo('${b.eleve.nom} ${b.eleve.postNom} ${b.eleve.prenom}'
          .toLowerCase());
    });
    return liste;
  }

  /// Libellé court d'une liste de mois (« Septembre → Décembre » si elle
  /// est continue).
  String libelleMoisAgents(List<String> mois) {
    final t = trierMoisScolaires(mois);
    if (t.isEmpty) return '—';
    if (t.length == 1) return t.first;
    final i0 = months.indexOf(t.first);
    final i1 = months.indexOf(t.last);
    if (i1 - i0 + 1 == t.length) return '${t.first} → ${t.last}';
    return t.join(', ');
  }

  // --------------------------------------------------------------------------
  // RAPPORTS PDF
  // --------------------------------------------------------------------------

  pw.Widget _enteteRapportAgents(String titre, List<String> lignes) {
    return pw.Column(children: [
      pw.Center(
        child: pw.Text(config.schoolName.toUpperCase(),
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
      ),
      pw.SizedBox(height: 4),
      pw.Center(
        child: pw.Text(titre,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      ),
      for (final l in lignes) ...[
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(l,
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(fontSize: 10)),
        ),
      ],
      pw.SizedBox(height: 2),
      pw.Center(
        child: pw.Text("Imprimé le : $_dateGenerationFormatee",
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ),
      pw.SizedBox(height: 8),
      pw.Container(
        padding: const pw.EdgeInsets.all(6),
        decoration: pw.BoxDecoration(
          color: PdfColors.brown50,
          border: pw.Border.all(color: PdfColors.brown300),
        ),
        child: pw.Text(
          "Enfants des agents de l'école : l'argent est déposé à "
              "l'administration. Ces montants ne figurent PAS dans la caisse "
              "ni dans les rapports généraux de l'école.",
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.brown800),
        ),
      ),
      pw.SizedBox(height: 10),
    ]);
  }

  pw.Widget _carreChiffreAgents(String titre, String valeur, PdfColor c) {
    return pw.Expanded(
      child: pw.Container(
        margin: const pw.EdgeInsets.symmetric(horizontal: 3),
        padding: const pw.EdgeInsets.all(6),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: c),
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Column(children: [
          pw.Text(titre,
              style: pw.TextStyle(fontSize: 8, color: c),
              textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 2),
          pw.Text(valeur,
              style: pw.TextStyle(
                  fontSize: 12, fontWeight: pw.FontWeight.bold, color: c)),
        ]),
      ),
    );
  }

  /// Rapport de paiement des enfants d'agents : situation de chacun sur les
  /// mois choisis (payés, partiels, non payés), totaux, et autres frais.
  Future<Map<String, dynamic>> genererRapportEnfantsAgentsPdf({
    required List<String> mois,
    FiltreOrdreAgents filtre = FiltreOrdreAgents.tous,
    String? section,
    String? classe,
    String? city,
    bool avecAutresFrais = true,
  }) async {
    final situations = situationsEnfantsAgents(
        mois: mois, filtre: filtre, section: section, classe: classe);
    final toutes = situationsEnfantsAgents(
        mois: mois, section: section, classe: classe);
    final int nbEnOrdre = toutes.where((s) => s.enOrdre).length;
    final double totalRequis =
    situations.fold(0.0, (a, s) => a + s.requis);
    final double totalPaye = situations.fold(0.0, (a, s) => a + s.paye);
    final double totalReste = situations.fold(0.0, (a, s) => a + s.reste);
    final double totalAutres =
    situations.fold(0.0, (a, s) => a + s.autresFraisPayes);

    final rows = <List<String>>[];
    for (int i = 0; i < situations.length; i++) {
      final s = situations[i];
      final e = s.eleve;
      String etat;
      if (s.enOrdre) {
        etat = 'EN ORDRE';
      } else {
        final manque = [...s.moisPartiels.map((m) => '$m (partiel)'),
          ...s.moisNonPayes];
        etat = 'Manque : ${manque.join(', ')}';
      }
      rows.add([
        '${i + 1}',
        '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' '),
        e.classe,
        [e.agentNom, e.agentFonction]
            .where((x) => x.trim().isNotEmpty)
            .join(' — '),
        formatMontant(s.paye),
        formatMontant(s.reste),
        etat,
      ]);
    }

    final lignes = <String>[
      "Mois : ${libelleMoisAgents(mois)}  |  Liste : ${libelleFiltreOrdreAgents(filtre)}",
      "Section : ${section ?? 'Toutes'}  |  Classe : ${classe ?? 'Toutes'}",
    ];

    // Autres frais, détaillés par élève.
    final autresRows = <List<String>>[];
    if (avecAutresFrais) {
      int n = 0;
      for (final s in situations) {
        for (final p in paiementsAutresFraisEnfantAgent(s.eleve).reversed) {
          n++;
          final d = p.date;
          autresRows.add([
            '$n',
            '${s.eleve.nom} ${s.eleve.postNom} ${s.eleve.prenom}'
                .replaceAll(RegExp(r'\s+'), ' '),
            s.eleve.classe,
            p.trancheLibelle.isNotEmpty
                ? '${p.autreFraisNom} - ${p.trancheLibelle}'
                : p.autreFraisNom,
            '${d.day.toString().padLeft(2, '0')}/'
                '${d.month.toString().padLeft(2, '0')}/${d.year}',
            formatMontant(p.montant),
          ]);
        }
      }
    }

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (ctx) => [
          _enteteRapportAgents(
              "RAPPORT DES ENFANTS DES AGENTS — Année $currentYear", lignes),
          pw.Row(children: [
            _carreChiffreAgents('ENFANTS (LISTE)', '${situations.length}',
                PdfColors.indigo800),
            _carreChiffreAgents('EN ORDRE', '$nbEnOrdre / ${toutes.length}',
                PdfColors.green800),
            _carreChiffreAgents('ATTENDU', '${formatMontant(totalRequis)} FC',
                PdfColors.grey800),
            _carreChiffreAgents('CONFIRMÉ (ADMINISTRATION)',
                '${formatMontant(totalPaye)} FC', PdfColors.green800),
            _carreChiffreAgents('RESTE', '${formatMontant(totalReste)} FC',
                PdfColors.red800),
            if (avecAutresFrais)
              _carreChiffreAgents('AUTRES FRAIS',
                  '${formatMontant(totalAutres)} FC', PdfColors.brown800),
          ]),
          pw.SizedBox(height: 12),
          if (rows.isEmpty)
            pw.Center(
                child: pw.Text("Aucun enfant d'agent dans cette liste.",
                    style: const pw.TextStyle(fontSize: 11)))
          else
            pw.TableHelper.fromTextArray(
              headers: [
                'N°', 'Élève', 'Classe', 'Agent (parent)', 'Confirmé (FC)',
                'Reste (FC)', 'Situation'
              ],
              data: rows,
              columnWidths: _buildColumnWidths([0.4, 2.2, 1.0, 1.8, 1.0, 1.0, 2.6]),
              headerStyle: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white),
              headerDecoration:
              const pw.BoxDecoration(color: PdfColors.brown700),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellPadding:
              const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              cellAlignments: {
                0: pw.Alignment.center,
                4: pw.Alignment.centerRight,
                5: pw.Alignment.centerRight,
              },
              oddRowDecoration:
              const pw.BoxDecoration(color: PdfColors.brown50),
            ),
          if (avecAutresFrais && autresRows.isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text("AUTRES FRAIS CONFIRMÉS",
                style: pw.TextStyle(
                    fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: ['N°', 'Élève', 'Classe', 'Frais', 'Date', 'Montant (FC)'],
              data: autresRows,
              columnWidths: _buildColumnWidths([0.4, 2.2, 1.0, 2.4, 1.0, 1.0]),
              headerStyle: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white),
              headerDecoration:
              const pw.BoxDecoration(color: PdfColors.brown700),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignments: {
                0: pw.Alignment.center,
                5: pw.Alignment.centerRight,
              },
            ),
          ],
          ..._buildSignatureSection(city),
        ],
      ),
    );
    return _savePdf(pdf, 'enfants_agents',
        'rapport_${libelleFiltreOrdreAgents(filtre).toLowerCase().replaceAll(' ', '_')}');
  }

  /// Liste simple des enfants d'agents (sans montants), avec leur parent
  /// agent, pour la direction.
  Future<Map<String, dynamic>> genererListeEnfantsAgentsPdf({
    String? section,
    String? classe,
    String? city,
  }) async {
    final situations = situationsEnfantsAgents(
        mois: const [], section: section, classe: classe);
    final rows = <List<String>>[];
    for (int i = 0; i < situations.length; i++) {
      final e = situations[i].eleve;
      rows.add([
        '${i + 1}',
        e.id,
        '${e.nom} ${e.postNom} ${e.prenom}'.replaceAll(RegExp(r'\s+'), ' '),
        e.classe,
        e.section,
        e.agentNom,
        e.agentFonction,
      ]);
    }
    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (ctx) => [
          _enteteRapportAgents(
              "LISTE DES ENFANTS DES AGENTS — Année $currentYear", [
            "Section : ${section ?? 'Toutes'}  |  Classe : ${classe ?? 'Toutes'}"
                "  |  Total : ${rows.length} élève(s)",
          ]),
          if (rows.isEmpty)
            pw.Center(
                child: pw.Text("Aucun enfant d'agent.",
                    style: const pw.TextStyle(fontSize: 11)))
          else
            pw.TableHelper.fromTextArray(
              headers: [
                'N°', 'ID', 'Élève', 'Classe', 'Section', 'Agent (parent)',
                'Fonction'
              ],
              data: rows,
              columnWidths:
              _buildColumnWidths([0.4, 1.0, 2.4, 1.0, 1.2, 2.0, 1.4]),
              headerStyle: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white),
              headerDecoration:
              const pw.BoxDecoration(color: PdfColors.brown700),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignments: {0: pw.Alignment.center},
              oddRowDecoration:
              const pw.BoxDecoration(color: PdfColors.brown50),
            ),
          ..._buildSignatureSection(city),
        ],
      ),
    );
    return _savePdf(pdf, 'enfants_agents', 'liste');
  }
}
