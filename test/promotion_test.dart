// ============================================================================
// PASSATION VERS LA NOUVELLE ANNÉE (promoteStudents)
// Aucun fichier de vraies données : tout est écrit dans un dossier temporaire.
// ============================================================================
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';

late String dossier;

FraisScolaires ecole() {
  final fs = FraisScolaires();
  fs.currentYear = '2025-2026';
  fs.config.sections = ['Primaire', 'Secondaire'];
  fs.config.classesBySection['Primaire'] = ['5', '6'];
  fs.config.classesBySection['Secondaire'] = ['1', '2'];
  fs.config.subClassesByClasse['Primaire|5'] = ['A', 'B'];
  fs.config.subClassesByClasse['Primaire|6'] = ['A'];
  fs.history[fs.currentYear] = fs.currentData;
  return fs;
}

Eleve eleve(String id, String classe, String section) => Eleve(
      id: id,
      nom: 'NOM$id',
      postNom: 'POST$id',
      prenom: 'PRE$id',
      classe: classe,
      section: section,
      pereNom: 'Papa $id',
      mereNom: 'Maman $id',
      adresse: 'Avenue $id',
      dateNaissance: '2015-01-0$id',
      photoBase64: 'photo$id',
      customFields: {'Sexe': 'F'},
      montantMensuelPersonnalise: 12000,
      exceptionsMoisPersonnalisees: {'Mars': 0},
      moisDebloque: 'Mai',
    )
      ..paid = {'Septembre': 12000}
      ..transactions = [
        {'id': 't$id', 'mois': 'Septembre', 'amount': 12000}
      ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canal, (MethodCall call) async => dossier);

  setUp(() {
    dossier = Directory.systemTemp.createTempSync('promotion_').path;
  });

  test('avertissements : classe sûre, dernière classe, classe inexistante',
      () {
    final fs = ecole();
    expect(fs.avertissementPromotion(eleve('1', '5 A', 'Primaire')), isNull);
    // 5 B → 6 B : la 6e n'a que la sous-classe A
    expect(fs.avertissementPromotion(eleve('2', '5 B', 'Primaire')),
        contains("n'existe pas"));
    // 6 A : dernière classe du primaire
    expect(fs.avertissementPromotion(eleve('3', '6 A', 'Primaire')),
        contains('Dernière classe'));
    // classe inconnue
    expect(fs.avertissementPromotion(eleve('4', '9', 'Primaire')),
        contains('introuvable'));
    expect(fs.classeExisteDansSection('Primaire', '6 A'), isTrue);
    expect(fs.classeExisteDansSection('Primaire', '6 B'), isFalse);
    expect(fs.classeExisteDansSection('Primaire', '6'), isFalse);
    expect(fs.classeExisteDansSection('Secondaire', '1'), isTrue);
  });

  test('passation : monte, redouble, abandon, classe choisie', () async {
    final fs = ecole();
    final monte = eleve('1', '5 A', 'Primaire');
    final redouble = eleve('2', '5 A', 'Primaire');
    final quitte = eleve('3', '5 A', 'Primaire');
    final finaliste = eleve('4', '6 A', 'Primaire');
    fs.currentData.eleves.addAll([monte, redouble, quitte, finaliste]);

    final r = await fs.promoteStudents(
      studentsToProcess: fs.currentData.eleves,
      passToNextYear: {'3': false},
      monterClasse: {'2': false},
      targetYear: '2026-2027',
      classeChoisie: {
        '4': const ClasseCible(classe: '1', section: 'Secondaire'),
      },
    );

    expect(r['promoted'], 3);
    expect(r['abandoned'], 1);
    expect(r['redoublants'], 1);
    expect(r['choisis'], 1);

    final nouv = {for (final e in fs.history['2026-2027']!.eleves) e.id: e};
    expect(nouv.keys.toSet(), {'1', '2', '4'});
    expect(nouv['1']!.classe, '6 A');
    expect(nouv['2']!.classe, '5 A');
    expect(nouv['4']!.classe, '1');
    expect(nouv['4']!.section, 'Secondaire');

    // Toute la fiche est reprise…
    final e = nouv['1']!;
    expect(e.pereNom, 'Papa 1');
    expect(e.mereNom, 'Maman 1');
    expect(e.adresse, 'Avenue 1');
    expect(e.dateNaissance, '2015-01-01');
    expect(e.photoBase64, 'photo1');
    expect(e.customFields, {'Sexe': 'F'});
    expect(e.montantMensuelPersonnalise, 12000);
    // … mais pas les paiements ni les réglages de l'ancienne année.
    expect(e.paid, isEmpty);
    expect(e.transactions, isEmpty);
    expect(e.exceptionsMoisPersonnalisees, isEmpty);
    expect(e.moisDebloque, isNull);
    // La copie est indépendante de l'original.
    e.customFields['Sexe'] = 'M';
    expect(monte.customFields['Sexe'], 'F');

    // L'année actuelle n'a pas bougé.
    expect(fs.currentYear, '2025-2026');
    expect(fs.currentData.eleves.length, 4);
    expect(monte.classe, '5 A');
    expect(monte.paid, {'Septembre': 12000});
  });

  test('passation refaite : classe mise à jour, fiche jamais écrasée',
      () async {
    final fs = ecole();
    final a = eleve('1', '5 A', 'Primaire');
    fs.currentData.eleves.add(a);
    await fs.promoteStudents(
      studentsToProcess: fs.currentData.eleves,
      passToNextYear: const {},
      monterClasse: const {},
      targetYear: '2026-2027',
    );
    final copie = fs.history['2026-2027']!.eleves.single;
    copie.adresse = 'Nouvelle adresse';
    copie.pereNom = '';
    copie.paid = {'Septembre': 5000};

    await fs.promoteStudents(
      studentsToProcess: fs.currentData.eleves,
      passToNextYear: const {},
      monterClasse: {'1': false},
      targetYear: '2026-2027',
    );
    final apres = fs.history['2026-2027']!.eleves;
    expect(apres.length, 1);
    expect(apres.single.classe, '5 A');
    expect(apres.single.adresse, 'Nouvelle adresse');
    expect(apres.single.pereNom, 'Papa 1');
    expect(apres.single.paid, {'Septembre': 5000});
  });

  test("refus : année de destination = année actuelle ou vide", () async {
    final fs = ecole();
    final a = eleve('1', '5 A', 'Primaire');
    fs.currentData.eleves.add(a);
    expect(
      () => fs.promoteStudents(
        studentsToProcess: fs.currentData.eleves,
        passToNextYear: const {},
        monterClasse: const {},
        targetYear: ' 2025-2026 ',
      ),
      throwsStateError,
    );
    expect(
      () => fs.promoteStudents(
        studentsToProcess: fs.currentData.eleves,
        passToNextYear: const {},
        monterClasse: const {},
        targetYear: '  ',
      ),
      throwsArgumentError,
    );
    expect(a.classe, '5 A');
    expect(fs.history.keys, ['2025-2026']);
  });
}
