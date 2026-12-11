import 'package:c_schollapp/app_state.dart';
import 'package:c_schollapp/services/annonces_ecole.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 📢 Annonces de l'administrateur EduPay (boîte de dialogue obligatoire).
void main() {
  setUp(() => AnnoncesEcole.verificationsAuto = false);

  const a1 = Annonce(id: 'ANN1', titre: 'Participation', texte: 'TEXTE 1');
  const a2 = Annonce(id: 'ANN2', titre: 'Deuxième', texte: 'TEXTE 2');

  Future<void> monter(WidgetTester tester) async {
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: AppState(),
      child: MaterialApp(
        builder: (context, child) => GardeAnnonces(child: child!),
        home: Scaffold(
          body: Center(
            child: ElevatedButton(
                onPressed: () {}, child: const Text('GESTION')),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  Finder bouton() => find.ancestor(
      of: find.byIcon(Icons.check),
      matching: find.byWidgetPredicate((w) => w is FilledButton));
  bool actif(WidgetTester t) =>
      t.widget<FilledButton>(bouton()).onPressed != null;

  testWidgets('AN-1 : annonce affichée, bouton bloqué 15 s, puis disparaît',
      (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await AnnoncesEcole.instance.charger();
    await monter(tester);
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsNothing);

    await AnnoncesEcole.instance.appliquer('mapendo', [a1]);
    await tester.pump();
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsOneWidget);
    expect(find.text('TEXTE 1'), findsOneWidget);
    expect(actif(tester), isFalse);

    await tester.pump(const Duration(seconds: 10));
    expect(actif(tester), isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(actif(tester), isTrue);

    await tester.tap(bouton());
    await tester.pump();
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsNothing);
    expect(find.text('GESTION'), findsOneWidget);
  });

  testWidgets('AN-2 : gardée au redémarrage sans internet ; lue = plus affichée',
      (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await AnnoncesEcole.instance.charger();
    await AnnoncesEcole.instance.appliquer('MAPENDO', [a1, a2]);

    await AnnoncesEcole.instance.charger(); // « redémarrage »
    await monter(tester);
    expect(find.text('TEXTE 1'), findsOneWidget);
    expect(find.textContaining('2 annonces à lire'), findsOneWidget);

    await tester.pump(const Duration(seconds: 16));
    await tester.tap(bouton());
    await tester.pump();
    expect(find.text('TEXTE 2'), findsOneWidget);
    expect(actif(tester), isFalse); // nouveau délai pour la suivante

    await tester.pump(const Duration(seconds: 16));
    await tester.tap(bouton());
    await tester.pump();
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsNothing);

    await AnnoncesEcole.instance.charger();
    expect(AnnoncesEcole.instance.annonceAAfficher, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('annonces_admin_confirmations'),
        containsAll(['MAPENDO|ANN1', 'MAPENDO|ANN2']));
  });

  testWidgets("AN-3 : l'annonce d'une autre école ne s'affiche pas ; "
      'une annonce retirée disparaît', (tester) async {
    SharedPreferences.setMockInitialValues({'schoolCode': 'MAPENDO'});
    await AnnoncesEcole.instance.charger();
    await AnnoncesEcole.instance.appliquer('AUTRE', [a1]);
    await monter(tester);
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsNothing);

    await AnnoncesEcole.instance.appliquer('MAPENDO', [a2]);
    await tester.pump();
    expect(find.text('TEXTE 2'), findsOneWidget);
    await AnnoncesEcole.instance.appliquer('MAPENDO', []);
    await tester.pump();
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsNothing);
  });

  testWidgets('AN-4 : écran de connexion (aucune école) → pas d\'annonce',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await AnnoncesEcole.instance.charger();
    await AnnoncesEcole.instance.appliquer('MAPENDO', [a1]);
    await monter(tester);
    expect(find.text('ANNONCE TRÈS IMPORTANTE'), findsNothing);
  });
}
