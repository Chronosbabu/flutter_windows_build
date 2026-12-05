part of frais_scolaires;

// ============================================================================
// NETTOYAGE D'UN GROUPE DE DOUBLONS
// L'utilisateur choisit, dans un groupe de fiches qui sont le même élève :
//  • les fiches (matricules) qui RESTENT ;
//  • les paiements qui RESTENT (minerval, anciens paiements sans détail,
//    autres frais) et la fiche qui les reçoit.
// Tout le reste est supprimé de la liste. Une copie complète de ce qui est
// supprimé est gardée dans [FraisScolaires.doublonsSupprimes] (écran
// « Doublons supprimés »), sans jamais être comptée dans les totaux.
// ============================================================================

enum TypePaiementDoublon { minerval, ancien, autreFrais }

/// Un paiement d'une fiche du groupe, tel qu'affiché dans l'écran.
class PaiementDoublon {
  /// Fiche d'origine.
  final Eleve fiche;
  final TypePaiementDoublon type;

  /// Paiement du minerval (type minerval).
  final Map<String, dynamic>? transaction;

  /// Ancien paiement sans détail (type ancien) : mois et montant.
  final String moisAncien;
  final double montantAncien;

  /// Paiement d'un autre frais (type autreFrais).
  final AutreFraisPaiement? autreFrais;

  PaiementDoublon._({
    required this.fiche,
    required this.type,
    this.transaction,
    this.moisAncien = '',
    this.montantAncien = 0,
    this.autreFrais,
  });

  double get montant {
    switch (type) {
      case TypePaiementDoublon.minerval:
        return (transaction!['amount'] as num?)?.toDouble() ?? 0;
      case TypePaiementDoublon.ancien:
        return montantAncien;
      case TypePaiementDoublon.autreFrais:
        return autreFrais!.montant;
    }
  }

  String get date {
    switch (type) {
      case TypePaiementDoublon.minerval:
        return transaction!['date']?.toString() ?? '';
      case TypePaiementDoublon.ancien:
        return '';
      case TypePaiementDoublon.autreFrais:
        return autreFrais!.date.toIso8601String().split('T').first;
    }
  }

  /// Mois (minerval) ou nom du frais (autres frais).
  String get libelle {
    switch (type) {
      case TypePaiementDoublon.minerval:
        return 'Minerval — ${transaction!['mois'] ?? ''}';
      case TypePaiementDoublon.ancien:
        return 'Minerval — $moisAncien (ancien paiement sans détail)';
      case TypePaiementDoublon.autreFrais:
        final t = autreFrais!.trancheLibelle;
        return '${autreFrais!.autreFraisNom}${t.isEmpty ? '' : ' — $t'}';
    }
  }

  /// Identifiant du paiement (vide pour un ancien paiement).
  String get idPaiement {
    switch (type) {
      case TypePaiementDoublon.minerval:
        return transaction!['id']?.toString().trim() ?? '';
      case TypePaiementDoublon.ancien:
        return '';
      case TypePaiementDoublon.autreFrais:
        return autreFrais!.id;
    }
  }

  /// Signature pour repérer les copies d'un même paiement entre fiches.
  String get signature => '${type.name}|$date|$libelle|${montant.round()}';

  Map<String, dynamic> versJson() => {
        'type': type.name,
        'ficheId': fiche.id,
        'eleve': '${fiche.nom} ${fiche.postNom} ${fiche.prenom}'.trim(),
        'libelle': libelle,
        'montant': montant,
        'date': date,
        if (transaction != null)
          'transaction': json.decode(json.encode(transaction)),
        if (type == TypePaiementDoublon.ancien) 'mois': moisAncien,
        if (autreFrais != null) 'autreFrais': autreFrais!.toJson(),
      };
}

extension FraisScolairesDoublons on FraisScolaires {
  /// Tous les paiements des fiches du groupe : minerval, anciens paiements
  /// sans détail (fiche sans transaction), autres frais de l'année en cours
  /// (rattachés à la première fiche du groupe qui porte ce matricule).
  List<PaiementDoublon> paiementsDuGroupe(List<Eleve> fiches) {
    final out = <PaiementDoublon>[];
    for (final f in fiches) {
      if (f.transactions.isEmpty) {
        for (final m in months) {
          final v = f.paid[m] ?? 0;
          if (v > 0) {
            out.add(PaiementDoublon._(
                fiche: f,
                type: TypePaiementDoublon.ancien,
                moisAncien: m,
                montantAncien: v));
          }
        }
        f.paid.forEach((m, v) {
          if (!months.contains(m) && v > 0) {
            out.add(PaiementDoublon._(
                fiche: f,
                type: TypePaiementDoublon.ancien,
                moisAncien: m,
                montantAncien: v));
          }
        });
      } else {
        for (final t in f.transactions) {
          out.add(PaiementDoublon._(
              fiche: f, type: TypePaiementDoublon.minerval, transaction: t));
        }
      }
    }
    final vus = <String>{};
    final liste = autresFraisPaiementsByYear[currentYear] ?? const [];
    for (final f in fiches) {
      if (f.id.isEmpty || !vus.add(f.id)) continue;
      for (final p in liste) {
        if (p.eleveId == f.id) {
          out.add(PaiementDoublon._(
              fiche: f, type: TypePaiementDoublon.autreFrais, autreFrais: p));
        }
      }
    }
    return out;
  }

  /// Applique le choix de l'utilisateur sur un groupe de doublons.
  /// [gardees] : fiches qui restent (au moins une). [paiementsGardes] :
  /// paiement → fiche qui le reçoit (une des fiches gardées). Tout paiement
  /// du groupe absent de [paiementsGardes] est supprimé. [infosDe] : fiche
  /// dont on reprend le nom et la classe (seulement s'il reste une fiche).
  /// Renvoie un message d'erreur, ou null si tout est fait.
  Future<String?> nettoyerGroupeDoublon({
    required List<Eleve> fiches,
    required Set<Eleve> gardees,
    required Map<PaiementDoublon, Eleve> paiementsGardes,
    Eleve? infosDe,
  }) async {
    bool dansGroupe(Eleve e) => fiches.any((f) => identical(f, e));
    bool estGardee(Eleve e) => gardees.any((g) => identical(g, e));
    if (gardees.isEmpty) {
      return 'Choisissez au moins une fiche (matricule) à garder.';
    }
    if (!gardees.every(dansGroupe)) {
      return 'Une fiche gardée ne fait pas partie de ce groupe.';
    }
    for (final f in fiches) {
      if (!currentData.eleves.any((e) => identical(e, f))) {
        return "Une des fiches n'est plus dans la liste de cette année : "
            "relancez la recherche.";
      }
    }
    for (final d in paiementsGardes.values) {
      if (!estGardee(d)) {
        return 'Un paiement gardé est envoyé vers une fiche supprimée.';
      }
    }

    await _creerCopieSecuriteLocale('avant_nettoyage_doublons');

    final tous = paiementsDuGroupe(fiches);
    final gardeesListe = fiches.where(estGardee).toList();
    final supprimees = fiches.where((f) => !estGardee(f)).toList();
    final Eleve? infos =
        (gardeesListe.length == 1 && infosDe != null && dansGroupe(infosDe))
            ? infosDe
            : null;
    Map<String, dynamic> copie(Eleve e) =>
        json.decode(json.encode(e.toJson())) as Map<String, dynamic>;
    Map<String, dynamic> copieSansPhoto(Eleve e) =>
        copie(e)..remove('photoBase64');

    // Le même paiement peut être représenté par deux objets différents
    // (liste de l'écran / liste recalculée ici) : on compare ce qu'ils
    // désignent.
    bool memePaiement(PaiementDoublon x, PaiementDoublon y) =>
        identical(x, y) ||
        (identical(x.fiche, y.fiche) &&
            x.type == y.type &&
            identical(x.transaction, y.transaction) &&
            identical(x.autreFrais, y.autreFrais) &&
            x.moisAncien == y.moisAncien);
    PaiementDoublon? trouverGarde(PaiementDoublon p) {
      for (final k in paiementsGardes.keys) {
        if (memePaiement(k, p)) return k;
      }
      return null;
    }

    // ---- copie de ce qui est supprimé (AVANT toute modification) ----
    final String maintenant = DateTime.now().toIso8601String();
    final entree = <String, dynamic>{
      'id': 'DBL${DateTime.now().microsecondsSinceEpoch}',
      'date': maintenant,
      'annee': currentYear,
      'nom': () {
        final e = infos ?? gardeesListe.first;
        return '${e.nom} ${e.postNom} ${e.prenom}'
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
      }(),
      'fichesAvant': [for (final f in fiches) copieSansPhoto(f)],
      'fichesSupprimees': [for (final f in supprimees) copie(f)],
      'paiementsSupprimes': [
        for (final p in tous)
          if (trouverGarde(p) == null) p.versJson(),
      ],
      'paiementsDeplaces': <Map<String, dynamic>>[],
    };

    // ---- minerval : nouvelles listes de paiements des fiches gardées ----
    final idsAvant = <Eleve, Set<String>>{
      for (final g in gardeesListe)
        g: g.transactions
            .map((t) => t['id']?.toString().trim() ?? '')
            .where((i) => i.isNotEmpty)
            .toSet(),
    };
    Set<String> idsAvantDe(Eleve g) =>
        idsAvant.entries.firstWhere((e) => identical(e.key, g)).value;
    final nouvelles = <Eleve, List<Map<String, dynamic>>>{
      for (final g in gardeesListe) g: <Map<String, dynamic>>[],
    };
    List<Map<String, dynamic>> listeDe(Eleve g) =>
        nouvelles.entries.firstWhere((e) => identical(e.key, g)).value;
    final anciensSurPlace = <Eleve, Map<String, double>>{};
    final anciensDeplaces = <Eleve, List<PaiementDoublon>>{};
    final today = DateTime.now().toString().split(' ').first;
    var compteur = 0;
    String nouvelId() =>
        'TX${DateTime.now().microsecondsSinceEpoch}_${compteur++}_dbl';

    for (final p in tous) {
      final gardeP = trouverGarde(p);
      if (gardeP == null) continue;
      final dest = paiementsGardes[gardeP]!;
      final bool deplace = !identical(dest, p.fiche);
      if (deplace) {
        (entree['paiementsDeplaces'] as List).add({
          ...p.versJson(),
          'vers': dest.id,
        });
      }
      switch (p.type) {
        case TypePaiementDoublon.minerval:
          final t = Map<String, dynamic>.from(p.transaction!);
          final id = t['id']?.toString().trim() ?? '';
          // ⚡ Un paiement qui change de fiche reçoit un nouvel identifiant
          // (sinon la synchronisation le croirait supprimé sur le serveur),
          // sauf si la fiche qui le reçoit avait déjà ce paiement.
          if (deplace && !(id.isNotEmpty && idsAvantDe(dest).contains(id))) {
            if (id.isNotEmpty) t['idAvantDoublon'] = id;
            t['id'] = nouvelId();
          }
          final liste = listeDe(dest);
          final idFinal = t['id']?.toString().trim() ?? '';
          if (idFinal.isNotEmpty &&
              liste.any((x) => (x['id']?.toString().trim() ?? '') == idFinal)) {
            continue; // même paiement gardé deux fois : une seule copie
          }
          liste.add(t);
          break;
        case TypePaiementDoublon.ancien:
          if (deplace) {
            (anciensDeplaces[dest] ??= []).add(p);
          } else {
            (anciensSurPlace[dest] ??= {})[p.moisAncien] = p.montantAncien;
          }
          break;
        case TypePaiementDoublon.autreFrais:
          break;
      }
    }

    for (final g in gardeesListe) {
      final liste = listeDe(g);
      final List<PaiementDoublon> recus = anciensDeplaces.entries
          .where((e) => identical(e.key, g))
          .expand((e) => e.value)
          .toList();
      final Map<String, double> surPlace = anciensSurPlace.entries
          .where((e) => identical(e.key, g))
          .fold<Map<String, double>>({}, (m, e) => m..addAll(e.value));
      final String avant = json.encode([g.transactions, g.paid]);
      if (liste.isEmpty && recus.isEmpty) {
        // Aucun paiement détaillé : seuls les anciens paiements gardés.
        g.transactions = [];
        g.paid
          ..clear()
          ..addAll(surPlace);
      } else {
        // Anciens paiements (sans détail) transformés en paiements datés
        // d'aujourd'hui, pour que tout soit compté de la même façon.
        surPlace.forEach((m, v) {
          liste.add({
            'id': nouvelId(),
            'date': today,
            'mois': m,
            'amount': v,
            'repriseDoublon': true,
          });
        });
        for (final p in recus) {
          liste.add({
            'id': nouvelId(),
            'date': today,
            'mois': p.moisAncien,
            'amount': p.montantAncien,
            'repriseDoublon': true,
          });
        }
        liste.sort((a, b) => (a['date'] ?? '')
            .toString()
            .compareTo((b['date'] ?? '').toString()));
        g.transactions = liste;
        if (json.encode([g.transactions, g.paid]) != avant) {
          recalculerRepartitionMoisPourEleve(g);
        }
      }
    }

    // ---- nom, classe et informations de la fiche gardée ----
    if (gardeesListe.length == 1) {
      final g = gardeesListe.first;
      if (infos != null && !identical(infos, g)) {
        g
          ..nom = infos.nom
          ..postNom = infos.postNom
          ..prenom = infos.prenom
          ..classe = infos.classe
          ..section = infos.section;
      }
      for (final r in supprimees) {
        if (g.pereNom.trim().isEmpty) g.pereNom = r.pereNom;
        if (g.mereNom.trim().isEmpty) g.mereNom = r.mereNom;
        if (g.adresse.trim().isEmpty) g.adresse = r.adresse;
        if (g.dateNaissance.trim().isEmpty) g.dateNaissance = r.dateNaissance;
        if ((g.photoBase64 ?? '').isEmpty) g.photoBase64 = r.photoBase64;
        r.customFields.forEach((k, v) {
          if ((g.customFields[k] ?? '').trim().isEmpty) g.customFields[k] = v;
        });
      }
    }

    // ---- autres frais ----
    final listeAf = autresFraisPaiementsByYear[currentYear];
    final fraisTouches = <String>{};
    if (listeAf != null) {
      for (final p in tous) {
        if (p.type != TypePaiementDoublon.autreFrais) continue;
        final af = p.autreFrais!;
        final gardeP = trouverGarde(p);
        fraisTouches.add(af.autreFraisId);
        if (gardeP == null) {
          listeAf.removeWhere((x) => identical(x, af));
          if (af.id.isNotEmpty) paiementsAutresFraisAnnules.add(af.id);
        } else {
          final dest = paiementsGardes[gardeP]!;
          if (af.eleveId != dest.id) {
            af
              ..eleveId = dest.id
              ..eleveNom = ''
              ..eleveClasse = ''
              ..eleveSection = '';
          }
        }
      }
    }

    // ---- retrait des fiches supprimées ----
    for (final r in supprimees) {
      _figerIdentitePaiementsAutresFrais(r);
    }
    currentData.eleves
        .removeWhere((e) => supprimees.any((r) => identical(r, e)));
    final idsRestants = currentData.eleves.map((e) => e.id).toSet();
    final g0 = gardeesListe.first;
    for (final r in supprimees) {
      if (r.id.isEmpty || idsRestants.contains(r.id)) continue;
      // Trace (sans paiements, donc jamais comptée) : empêche la fiche de
      // revenir depuis le serveur ou un autre ordinateur.
      if (!elevesSupprimesData.eleves.any((e) => e.id == r.id)) {
        elevesSupprimesData.eleves.add(Eleve.fromJson(copie(r))
          ..transactions = []
          ..paid = {});
        dateSuppressionEleves[r.id] = maintenant;
        motifSuppressionEleves[r.id] =
            'Doublon supprimé (gardé : ${gardeesListe.map((e) => e.id).join(', ')})';
      }
      for (var i = 0; i < receiptQueue.length; i++) {
        final q = receiptQueue[i];
        if (q['eleveId'] == r.id) receiptQueue[i] = {...q, 'eleveId': g0.id};
      }
    }
    for (final g in gardeesListe) {
      _figerIdentitePaiementsAutresFrais(g);
      for (final fid in fraisTouches) {
        final frais = _trouverAutreFrais(fid);
        if (frais != null) {
          _reaffecterTranchesPaiementsAutreFrais(frais, g, currentYear);
        }
      }
    }

    entree['resultat'] = [for (final g in gardeesListe) copieSansPhoto(g)];
    doublonsSupprimes.insert(0, entree);
    await saveData();
    await _journaliserSync({
      'action': 'nettoyage_doublons',
      'groupe': entree['nom'],
      'fiches_gardees': gardeesListe.map((e) => e.id).toList(),
      'fiches_supprimees': supprimees.map((e) => e.id).toList(),
      'paiements_supprimes': (entree['paiementsSupprimes'] as List).length,
    });
    return null;
  }
}
