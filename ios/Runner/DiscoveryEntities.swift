import AppIntents
import Foundation

@available(iOS 16, macOS 13, *)
struct CoffeeRecipe: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Recipe"
  static let defaultQuery = RecipeQuery()
  let recipe: DiscoveryCatalog.Recipe
  var id: String { recipe.id }
  @Property(title: "Recipe Name") var name: String
  @Property(title: "Brewing Method") var method: String
  @Property(title: "Coffee amount (g)") var coffee: Double
  @Property(title: "Water amount (ml)") var water: Double
  @Property(title: "Water temperature (°C)") var temperature: Double
  @Property(title: "Brew Time (s)") var seconds: Int

  // A saved Shortcut can contain old values even after an edit or opt-out.
  @MainActor
  func current() throws -> CoffeeRecipe {
    guard let row = DiscoveryStore.shared.catalog.allRecipes.first(where: { $0.id == id })
    else { throw DiscoveryCatalog.Invalid.catalog }
    return CoffeeRecipe(recipe: row)
  }

  init(recipe: DiscoveryCatalog.Recipe) {
    self.recipe = recipe
    name = recipe.name
    method = recipe.methodName
    coffee = recipe.coffee
    water = recipe.water
    temperature = recipe.temperature
    seconds = recipe.seconds
  }

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(recipe.name)", subtitle: "\(recipe.methodName)")
  }
}

@available(iOS 16, macOS 13, *)
struct RecipeQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [CoffeeRecipe] {
    let recipes = try await suggestedEntities()
    return identifiers.compactMap { id in recipes.first { $0.id == id } }
  }

  func suggestedEntities() async throws -> [CoffeeRecipe] {
    await DiscoveryStore.shared.catalog.allRecipes.map(CoffeeRecipe.init)
  }

  func entities(matching string: String) async throws -> [CoffeeRecipe] {
    await DiscoveryStore.shared.catalog.recipes(matching: string).map(CoffeeRecipe.init)
  }
}

@available(iOS 16, macOS 13, *)
struct BrewingMethod: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Brewing Method"
  static let defaultQuery = MethodQuery()
  let method: DiscoveryCatalog.Method
  var id: String { method.id }
  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(method.name)")
  }
}

@available(iOS 16, macOS 13, *)
struct MethodQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [BrewingMethod] {
    let methods = try await suggestedEntities()
    return identifiers.compactMap { id in methods.first { $0.id == id } }
  }

  func suggestedEntities() async throws -> [BrewingMethod] {
    await DiscoveryStore.shared.catalog.methods.map(BrewingMethod.init)
  }

  func entities(matching string: String) async throws -> [BrewingMethod] {
    await DiscoveryStore.shared.catalog.methods(matching: string).map(BrewingMethod.init)
  }
}

@available(iOS 16, macOS 13, *)
struct BrewAmounts: TransientAppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Brew Amounts"
  @Property(title: "Coffee amount (g)") var coffee: Double
  @Property(title: "Water amount (ml)") var water: Double

  var displayRepresentation: DisplayRepresentation {
    // Localize the unit labels while preserving the recipe’s grams and milliliters.
    let dose = Measurement(value: coffee, unit: UnitMass.grams)
      .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number))
    let volume = Measurement(value: water, unit: UnitVolume.milliliters)
      .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number))
    let amounts = "\(dose) · \(volume)"
    return DisplayRepresentation(title: "\(amounts)")
  }

  init() {}

  init(recipe: CoffeeRecipe, coffee: Double) {
    self.coffee = coffee
    // Keep the canonical ratio, matching RecipeDetailController. Only
    // round the displayed water amount, never the intermediate ratio.
    let scaled = coffee * (recipe.water / recipe.coffee)
    water = (scaled * 10).rounded() / 10
  }
}
