import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';
import 'package:c_schollapp/services/registre_eleves_pdf.dart';
import 'package:c_schollapp/utils/age_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('liste_pdf_age_').path;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (c) async => dir);
  messenger.setMockMethodCallHandler(
      const MethodChannel('open_file'), (c) async => '{"type":0}');

  test('le PDF contient tous les élèves de la liste filtrée', () async {
    final fs = FraisScolaires();
    fs.config.sections = ['Primaire'];
    final an = DateTime.now().year - 8;
    final eleves = <Eleve>[
      for (var i = 0; i < 36; i++)
        Eleve(
            id: 'CSA2025-${1000 + i}',
            nom: 'ELEVE${i.toString().padLeft(2, '0')}',
            postNom: 'P',
            prenom: 'X',
            classe: i < 20 ? '1ère A' : '2ème A',
            section: 'Primaire',
            dateNaissance: '15/06/$an'),
    ];
    for (final e in eleves) {
      expect(AgeUtils.calculerAge(e.dateNaissance), isNotNull);
    }
    final doc = RegistreEleves.documentListeSimple(
        fs: fs, eleves: eleves, description: 'Âge : 7 ans', compresser: false);
    final texte = latin1.decode(await doc.save());
    // Les 36 élèves sont écrits dans le PDF, aucun ne manque.
    for (var i = 0; i < 36; i++) {
      expect(texte.contains('ELEVE${i.toString().padLeft(2, '0')}'), isTrue,
          reason: 'élève $i absent du PDF');
    }
    // Chaque élève apparaît une seule fois.
    expect(RegExp(r'ELEVE\d\d').allMatches(texte).length, 36);
    // Les effectifs (le PDF écrit les mots un par un).
    expect(texte.contains('(36)'), isTrue);
    expect(texte.contains('(20)'), isTrue);
    expect(texte.contains('(16)'), isTrue);
  });
}
