import AppIntents
import Foundation

@available(iOS 16, macOS 13, *)
struct OpenBrewDiary: AppIntent {
  static let title: LocalizedStringResource = "Open Brew Diary"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let openAppWhenRun = true
  @available(iOS 26, macOS 26, *)
  static var supportedModes: IntentModes { .foreground }

  @MainActor
  func perform() async throws -> some IntentResult {
    DiscoveryLaunch.shared.open(.diary)
    return .result()
  }
}

@available(iOS 16, macOS 13, *)
struct OpenCoffeeBeans: AppIntent {
  static let title: LocalizedStringResource = "Open Coffee Beans"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let openAppWhenRun = true
  @available(iOS 26, macOS 26, *)
  static var supportedModes: IntentModes { .foreground }

  @MainActor
  func perform() async throws -> some IntentResult {
    DiscoveryLaunch.shared.open(.beans)
    return .result()
  }
}

@available(iOS 16, macOS 13, *)
struct OpenFavorites: AppIntent {
  static let title: LocalizedStringResource = "Open Favorites"
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let openAppWhenRun = true
  @available(iOS 26, macOS 26, *)
  static var supportedModes: IntentModes { .foreground }

  @MainActor
  func perform() async throws -> some IntentResult {
    DiscoveryLaunch.shared.open(.favorites)
    return .result()
  }
}

@available(iOS 16, macOS 13, *)
struct BrewAgain: AppIntent {
  static let title: LocalizedStringResource = "Brew Again"
  static let description = IntentDescription("Review the last brew you can repeat before starting the timer.")
  static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
  static let openAppWhenRun = true
  @available(iOS 26, macOS 26, *)
  static var supportedModes: IntentModes { .foreground }

  @MainActor
  func perform() async throws -> some IntentResult {
    DiscoveryLaunch.shared.open(.again)
    return .result()
  }
}

@available(iOS 16, macOS 13, *)
struct OpenCoffeeRecipe: OpenIntent {
  static let title: LocalizedStringResource = "Open Recipe"
  @Parameter(title: "Recipe") var target: CoffeeRecipe

  @MainActor
  func perform() async throws -> some IntentResult {
    DiscoveryLaunch.shared.open(.recipe, id: try target.current().id)
    return .result()
  }
}

@available(iOS 16, macOS 13, *)
struct BrowseMethod: OpenIntent {
  static let title: LocalizedStringResource = "Browse by Method"
  @Parameter(title: "Brewing Method") var target: BrewingMethod

  @MainActor
  func perform() async throws -> some IntentResult {
    DiscoveryLaunch.shared.open(.method, id: target.id)
    return .result()
  }
}

@available(iOS 16, macOS 13, *)
struct CoffeeShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: OpenCoffeeRecipe(),
      phrases: ["Open a recipe in \(.applicationName)", "Open \(\.$target) in \(.applicationName)"],
      shortTitle: "Open Recipe", systemImageName: "book"
    )
    AppShortcut(
      intent: BrowseMethod(),
      phrases: ["Browse by method in \(.applicationName)", "Show \(\.$target) recipes in \(.applicationName)"],
      shortTitle: "Browse by Method", systemImageName: "line.3.horizontal.decrease.circle"
    )
    AppShortcut(
      intent: BrewAgain(), phrases: ["Brew again with \(.applicationName)"],
      shortTitle: "Brew Again", systemImageName: "arrow.counterclockwise"
    )
    AppShortcut(
      intent: OpenBrewDiary(), phrases: ["Open my brew diary in \(.applicationName)"],
      shortTitle: "Brew Diary", systemImageName: "calendar"
    )
    AppShortcut(
      intent: OpenCoffeeBeans(), phrases: ["Show my coffee beans in \(.applicationName)"],
      shortTitle: "Coffee Beans", systemImageName: "bag"
    )
  }
}

@available(iOS 16, macOS 13, *)
struct FindCoffeeRecipes: AppIntent {
  static let title: LocalizedStringResource = "Find Recipes"
  @Parameter(title: "Search") var search: String?
  @Parameter(title: "Brewing Method") var method: BrewingMethod?

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<[CoffeeRecipe]> {
    let results = DiscoveryStore.shared.catalog.recipes(matching: search ?? "").map(CoffeeRecipe.init)
    let filtered = results.filter { method == nil || method?.id == $0.recipe.methodId }
    return .result(value: filtered)
  }
}

@available(iOS 16, macOS 13, *)
struct GetRecipeDetails: AppIntent {
  static let title: LocalizedStringResource = "Get Recipe Details"
  @Parameter(title: "Recipe") var recipe: CoffeeRecipe

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<CoffeeRecipe> {
    .result(value: try recipe.current())
  }
}

@available(iOS 16, macOS 13, *)
struct CalculateBrewAmounts: AppIntent {
  static let title: LocalizedStringResource = "Calculate Brew Amounts"
  @Parameter(title: "Recipe") var recipe: CoffeeRecipe
  @Parameter(title: "Coffee amount (g)", inclusiveRange: (0.1, 1000.0)) var coffee: Double

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<BrewAmounts> {
    guard (0.1...1000).contains(coffee) else { throw $coffee.needsValueError() }
    return .result(value: BrewAmounts(recipe: try recipe.current(), coffee: coffee))
  }
}

@available(iOS 16, macOS 13, *)
struct OpenRecipeWithDose: AppIntent {
  static let title: LocalizedStringResource = "Open Recipe with Dose"
  static let openAppWhenRun = true
  @available(iOS 26, macOS 26, *)
  static var supportedModes: IntentModes { .foreground }

  @Parameter(title: "Recipe") var recipe: CoffeeRecipe
  @Parameter(title: "Coffee amount (g)", inclusiveRange: (0.1, 1000.0)) var coffee: Double?

  @MainActor
  func perform() async throws -> some IntentResult {
    if let coffee, !(0.1...1000).contains(coffee) { throw $coffee.needsValueError() }
    DiscoveryLaunch.shared.open(.recipe, id: try recipe.current().id, coffee: coffee)
    return .result()
  }
}

// The schema requires iOS 27 on the declaration. OpenIntent allows just
// one intent per target type. Use a single assistant-only catalog target
// here, leaving the two iOS 16 Shortcuts and Spotlight entities intact.
#if compiler(>=6.4)
@available(iOS 27, macOS 27, *)
enum CatalogItem: AppEntity {
  case recipe(CoffeeRecipe)
  case method(BrewingMethod)

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Catalog Item"
  static let defaultQuery = CatalogItemQuery()

  var id: String {
    switch self {
    case let .recipe(recipe): return "recipe/\(recipe.id)"
    case let .method(method): return "method/\(method.id)"
    }
  }

  var displayRepresentation: DisplayRepresentation {
    switch self {
    case let .recipe(recipe): return recipe.displayRepresentation
    case let .method(method): return method.displayRepresentation
    }
  }

  @MainActor
  func open() throws {
    switch self {
    case let .recipe(recipe): DiscoveryLaunch.shared.open(.recipe, id: try recipe.current().id)
    case let .method(method): DiscoveryLaunch.shared.open(.method, id: method.id)
    }
  }
}

@available(iOS 27, macOS 27, *)
struct CatalogItemQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [CatalogItem] {
    let items = try await entities(matching: "")
    return identifiers.compactMap { id in items.first { $0.id == id } }
  }

  func entities(matching string: String) async throws -> [CatalogItem] {
    let methods = try await MethodQuery().entities(matching: string)
    let recipes = try await RecipeQuery().entities(matching: string)
    return methods.map(CatalogItem.method) + recipes.map(CatalogItem.recipe)
  }
}

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .system.open)
struct AssistantOpenCatalogItem: OpenIntent {
  static let title: LocalizedStringResource = "Open Catalog Item"
  static let isAssistantOnly = true
  @Parameter(title: "Catalog Item") var target: CatalogItem

  @MainActor
  func perform() async throws -> some IntentResult {
    try target.open()
    return .result()
  }
}
#endif
