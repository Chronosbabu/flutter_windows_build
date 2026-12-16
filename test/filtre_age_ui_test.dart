import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/frais_scolaires.dart';
import 'package:c_schollapp/models.dart';
import 'package:c_schollapp/screens/student_list_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('plugins.flutter.io/path_provider');
  final dir = Directory.systemTemp.createTempSync('age_ui_').path;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(ch, (c) async => dir);

  String naissance(int age) {
    final n = DateTime.now();
    return '01/01/${n.year - age - (n.month == 1 && n.day == 1 ? 0 : 0)}';
  }

  testWidgets('filtre par âge dans le registre', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fs = FraisScolaires();
    fs.config.sections = ['Primaire'];
    fs.config.classesBySection = {'Primaire': ['1ère A', '2ème A']};
    Eleve e(String id, String classe, int? age) => Eleve(
        id: 'CSA2025-00$id',
        nom: 'Nom$id',
        postNom: '',
        prenom: '',
        classe: classe,
        section: 'Primaire',
        dateNaissance: age == null ? '' : naissance(age));
    fs.currentData.eleves.addAll([
      e('1', '1ère A', 5), e('2', '1ère A', 5), e('3', '1ère A', 6),
      e('4', '1ère A', null), e('5', '2ème A', 5), e('6', '2ème A', 7),
    ]);
    await tester.pumpWidget(
        MaterialApp(home: StudentListScreen(fraisScolaires: fs)));
    await tester.pump();
    expect(find.text('Total : 6 élève(s)'), findsOneWidget);
    expect(find.text('5 ans : 3'), findsOneWidget);
    expect(find.text('Âge non renseigné : 1'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Âge (ex. 5 ou 5-7)'), '5');
    await tester.pump();
    expect(find.text('Élèves de 5 ans : 3'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Âge (ex. 5 ou 5-7)'), '5-6');
    await tester.pump();
    expect(find.text('Élèves de 5 à 6 ans : 4'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Âge (ex. 5 ou 5-7)'), '');
    await tester.pump();
    // Recherche « 7 ans » dans la barre de recherche.
    await tester.enterText(find.byType(TextField).first, 'les élèves qui ont 7 ans');
    await tester.pump();
    expect(find.text('Élèves de 7 ans : 1'), findsOneWidget);
    expect(find.textContaining('Nom6'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
