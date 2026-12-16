import 'package:flutter_test/flutter_test.dart';
import 'package:c_schollapp/utils/age_utils.dart';

void main() {
  test('lecture du filtre d\'âge', () {
    expect(AgeUtils.lireFiltreAges('5'), {5});
    expect(AgeUtils.lireFiltreAges(' 5 ans '), {5});
    expect(AgeUtils.lireFiltreAges('1 an'), {1});
    expect(AgeUtils.lireFiltreAges('5-7'), {5, 6, 7});
    expect(AgeUtils.lireFiltreAges('7-5'), {5, 6, 7});
    expect(AgeUtils.lireFiltreAges('5 à 7 ans'), {5, 6, 7});
    expect(AgeUtils.lireFiltreAges('5, 6, 8'), {5, 6, 8});
    expect(AgeUtils.lireFiltreAges('5 ans et 7 ans'), {5, 7});
    expect(AgeUtils.lireFiltreAges('les élèves qui ont 5 ans'), {5});
    expect(AgeUtils.lireFiltreAges("élèves de 6 à 8 ans"), {6, 7, 8});
    expect(AgeUtils.lireFiltreAges('5 ou 7'), {5, 7});
    expect(AgeUtils.lireFiltreAges(''), isNull);
    expect(AgeUtils.lireFiltreAges('Kalala'), isNull);
    expect(AgeUtils.lireFiltreAges('5-'), {5});
    expect(AgeUtils.lireFiltreAges('500'), isNull);
    expect(AgeUtils.libelleFiltreAges({5}), '5 ans');
    expect(AgeUtils.libelleFiltreAges({5, 6, 7}), '5 à 7 ans');
    expect(AgeUtils.libelleFiltreAges({5, 7, 9}), '5, 7 et 9 ans');
  });
}
