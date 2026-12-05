// ============================================================================
// OUTIL « ÉLÈVES EN DOUBLE » : repérage et fusion.
// Aucun fichier de vraies données : tout est écrit dans un dossier temporaire.
// ============================================================================
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';
import 'package:c_schollapp/services/doublons_eleves.dart';

late String dossier;

Eleve el(String id, String nom, String postNom, String prenom,
        {String classe = '5', List<Map<String, dynamic>>? tx}) =>
    Eleve(
        id: id,
        nom: nom,
        postNom: postNom,
        prenom: prenom,
        classe: classe,
        section: 'Primaire')
      ..transactions = tx ?? [];

Set<String> cles(List<PaireDoublon> l) => l.map((p) => p.cle).toSet();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canal, (MethodCall call) async => dossier);
  setUp(() => dossier = Directory.systemTemp.createTempSync('doublons_').path);

  group('repérage', () {
    test('faute de frappe, même nom, mot ajouté : repérés', () {
      final l = [
        el('A1', 'KABONGO', 'MUKENDI', 'Jean'),
        el('A2', 'KABANGO', 'MUKENDI', 'Jean'),
        el('B1', 'ILUNGA', 'KASONGO', 'Marie'),
        el('B2', 'ILUNGA', 'KASONGO', 'Marie'),
        el('C1', 'TSHIMANGA', 'BANZA', ''),
        el('C2', 'TSHIMANGA', 'BANZA', 'Pierre'),
      ];
      expect(cles(detecterDoublons(l)), {'A1|A2', 'B1|B2', 'C1|C2'});
    });

    test('frères et sœurs (prénom différent) : PAS signalés', () {
      final l = [
        el('F1', 'MBUYI', 'KALALA', 'Jean'),
        el('F2', 'MBUYI', 'KALALA', 'Paul'),
        el('F3', 'MBUYI', 'KALALA', 'Josué'),
      ];
      expect(detecterDoublons(l), isEmpty);
    });

    test('message de la synchronisation : repéré même si le nom a changé',
        () {
      final l = [
        el('E001', 'KABONGO', 'MUKENDI', 'Jean'),
        el('KA26X', 'LUMBALA', 'NGOY', 'Marie'),
      ];
      final journal = [
        {
          'action': 'synchronisation',
          'avertissements': [
            "Deux élèves différents avaient le même ID (E001) : LUMBALA NGOY "
                "Marie (saisi sur cet ordinateur) a reçu le nouvel ID KA26X ; "
                "KABONGO MUKENDI Jean garde l'ID E001."
          ],
        }
      ];
      final r = detecterDoublons(l, journal: journal);
      expect(r.length, 1);
      expect(r.single.signaleParSynchro, isTrue);
      expect(r.single.idOrigine, 'E001');
      expect(r.single.idRenomme, 'KA26X');
    });

    test('paire marquée « pas un doublon » : plus affichée', () {
      final l = [
        el('A1', 'KABONGO', 'MUKENDI', 'Jean'),
        el('A2', 'KABANGO', 'MUKENDI', 'Jean'),
      ];
      expect(detecterDoublons(l, ignorees: {'A1|A2'}), isEmpty);
    });
  });

  group('fusion', () {
    FraisScolaires ecole(List<Eleve> eleves) {
      final fs = FraisScolaires();
      fs.currentYear = '2025-2026';
      fs.config.sections = ['Primaire'];
      fs.config.classesBySection['Primaire'] = ['5', '6'];
      fs.history[fs.currentYear] = fs.currentData;
      fs.currentData.eleves.addAll(eleves);
      return fs;
    }

    test("garde l'ID d'origine, reprend le nouveau nom, regroupe les "
        'paiements sans doublon, archive l\'autre fiche', () async {
      final origine = el('E001', 'KABONGO', 'MUKENDI', 'Jean', tx: [
        {'id': 't1', 'mois': 'Septembre', 'amount': 10, 'date': '2025-09-01'},
      ]);
      final renomme = el('KA26X', 'KABANGO', 'MUKENDI', 'Jean', classe: '6',
          tx: [
            {'id': 't1', 'mois': 'Septembre', 'amount': 10,
              'date': '2025-09-01'},
            {'id': 't2', 'mois': 'Octobre', 'amount': 10,
              'date': '2025-10-01'},
          ]);
      final fs = ecole([origine, renomme]);
      fs.autresFraisPaiementsByYear['2025-2026'] = [
        AutreFraisPaiement(
          id: 'p1',
          autreFraisId: 'f',
          autreFraisNom: 'Tenue',
          eleveId: 'KA26X',
          montant: 5,
          date: DateTime(2025, 10, 2),
          enregistrePar: 'test',
        ),
      ];

      final err = await fs.fusionnerElevesEnDouble(
          garder: origine, retirer: renomme, reprendreInfosDeRetire: true);

      expect(err, isNull);
      expect(fs.currentData.eleves.length, 1);
      final e = fs.currentData.eleves.single;
      expect(e.id, 'E001');
      expect(e.nom, 'KABANGO');
      expect(e.classe, '6');
      expect(e.transactions.map((t) => t['id']), ['t1', 't2']);
      expect(fs.autresFraisPaiementsByYear['2025-2026']!.single.eleveId,
          'E001');
      final archive = fs.elevesSupprimesData.eleves.single;
      expect(archive.id, 'KA26X');
      expect(archive.transactions, isEmpty);
      expect(fs.getMotifSuppressionEleve('KA26X'), contains('E001'));
    });

    test('paiements anciens sans détail : fusion refusée, rien ne change',
        () async {
      final a = el('A1', 'KABONGO', 'MUKENDI', 'Jean');
      final b = el('A2', 'KABANGO', 'MUKENDI', 'Jean')
        ..paid = {'Septembre': 10};
      final fs = ecole([a, b]);

      final err = await fs.fusionnerElevesEnDouble(garder: a, retirer: b);

      expect(err, isNotNull);
      expect(fs.currentData.eleves.length, 2);
      expect(fs.elevesSupprimesData.eleves, isEmpty);
    });
  });

  group('groupes de doublons', () {
    test('plusieurs matricules et matricule répété : un seul groupe', () {
      final l = [
        el('CSMWM12026-0770', 'ILUNGA', 'KABANGE', 'ELVINE'),
        el('IL27C20', 'ILUNGA', 'KABANGE', 'ELVINE'),
        el('IL27CFL84', 'ILUNGA', 'KABANGE', 'ELVINE'),
        el('IL27CFL84', 'ILUNGA', 'KABANGE', 'ELVINE'),
        el('Z1', 'MBUYI', 'KALALA', 'JEAN'),
      ];
      final g = detecterGroupesDoublons(l);
      expect(g.length, 1);
      expect(g.single.fiches.length, 4);
      expect(g.single.nbMatricules, 3);
    });

    test('même matricule pour deux enfants différents : pas regroupés', () {
      final l = [
        el('CSMWM12026-0516', 'BUKASA', 'KANYIMBU', 'EBINO'),
        el('CSMWM12026-0516', 'MUTOMBO', 'KAPEND', 'FILS'),
      ];
      expect(detecterGroupesDoublons(l), isEmpty);
    });

    test('frères et sœurs (prénoms différents) : pas regroupés', () {
      final l = [
        el('A1', 'KASONGO', 'MWIKA', 'JUSTICIA'),
        el('A2', 'KASONGO', 'MWIKA', 'PAUL'),
      ];
      expect(detecterGroupesDoublons(l), isEmpty);
    });

    test('groupe marqué « pas un doublon » : caché', () {
      final l = [
        el('A1', 'KABEDI', 'KABEYA', 'SARAH'),
        el('A2', 'KABEDI', 'KABEYA', 'SARAH'),
        el('A2', 'KABEDI', 'KABEYA', 'SARAH'),
      ];
      final g = detecterGroupesDoublons(l).single;
      expect(g.cle, 'A1|A2|A2');
      expect(detecterGroupesDoublons(l, ignorees: {g.cle}), isEmpty);
    });
  });
}
