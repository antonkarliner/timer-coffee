import 'dart:async';

import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/screens/favorite_recipes_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

typedef _FavoriteRow = ({String id, String name, String brewingMethodId});

class _RecipeProvider extends ChangeNotifier implements RecipeProvider {
  final rows = StreamController<List<_FavoriteRow>>();
  final watchedLanguages = <String>[];
  final removeWrite = Completer<void>();
  int removeAttempts = 0;
  static const _recipe = (
    id: 'one',
    name: 'Café filtrado',
    brewingMethodId: 'v60',
  );

  void publishFavorite(bool isFavorite) {
    rows.add(isFavorite ? [_recipe] : []);
    notifyListeners();
  }

  @override
  Stream<List<_FavoriteRow>> watchFavoriteRecipeRows(String languageCode) {
    watchedLanguages.add(languageCode);
    return rows.stream;
  }

  @override
  Future<void> setFavorite(String recipeId, bool isFavorite) async {
    expect(recipeId, _recipe.id);
    if (!isFavorite) {
      removeAttempts++;
      await removeWrite.future;
    }
    publishFavorite(isFavorite);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'regional Favorites supports removal, undo and external changes',
    (tester) async {
      final provider = _RecipeProvider();
      addTearDown(() async {
        await provider.rows.close();
        provider.dispose();
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<RecipeProvider>.value(
          value: provider,
          child: MaterialApp(
            locale: const Locale('pt', 'BR'),
            supportedLocales: const [Locale('pt', 'BR')],
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const FavoriteRecipesScreen(),
          ),
        ),
      );
      provider.publishFavorite(true);
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(FavoriteRecipesScreen));
      expect(Localizations.localeOf(context), const Locale('pt', 'BR'));
      final loc = AppLocalizations.of(context)!;
      expect(provider.watchedLanguages, ['pt']);
      expect(find.text('Café filtrado'), findsOneWidget);

      await tester.tap(find.byTooltip(loc.removeFavorite));
      await tester.tap(find.byTooltip(loc.removeFavorite));
      await tester.pump();
      expect(provider.removeAttempts, 1);
      expect(find.text('Café filtrado'), findsOneWidget);
      expect(find.text(loc.favoriteRecipeRemoved), findsNothing);

      provider.removeWrite.complete();
      await tester.pumpAndSettle();
      expect(find.text('Café filtrado'), findsNothing);
      expect(find.text(loc.noFavoriteRecipesTitle), findsOneWidget);
      expect(find.text(loc.favoriteRecipeRemoved), findsOneWidget);

      await tester.tap(find.text(loc.undo));
      await tester.pumpAndSettle();
      expect(find.text('Café filtrado'), findsOneWidget);

      provider.publishFavorite(false);
      await tester.pumpAndSettle();
      expect(find.text(loc.noFavoriteRecipesTitle), findsOneWidget);
      provider.publishFavorite(true);
      await tester.pumpAndSettle();
      expect(find.text('Café filtrado'), findsOneWidget);
      expect(provider.watchedLanguages, ['pt']);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
