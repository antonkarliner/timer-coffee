import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';

/// The Home tab that a home-screen shortcut's route path stands for.
String? _homeTabRouteName(String routePath) => switch (routePath) {
  '/' => BrewingMethodsRoute.name,
  '/beans' => CoffeeBeansRoute.name,
  _ => null,
};

/// Shows the Home tab that [routePath] stands for, and reports whether it
/// did. Navigating to the path would not: the router matches `/beans` to
/// Home with its Beans tab and pushes a second Home over the first, so the
/// tab is switched to in place. Only while Home is the one page on the
/// stack — with pages above it nothing is dismissed, and the caller
/// navigates to the path as to any other route.
bool showHomeTabForShortcut(StackRouter router, String routePath) {
  final tabName = _homeTabRouteName(routePath);
  if (tabName == null || router.stackData.length != 1) return false;
  final homeTabs = router.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (homeTabs == null) return false;
  final tabIndex = homeTabs.stackData.indexWhere((tab) => tab.name == tabName);
  if (tabIndex < 0) return false;
  homeTabs.setActiveIndex(tabIndex);
  return true;
}
