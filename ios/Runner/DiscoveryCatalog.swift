import Foundation

/// The bundled seed and public cache contain only numeric recipe IDs.
/// Personal IDs are opaque and are never resolved against the seed.
struct DiscoveryCatalog: Codable, Equatable {
  struct Recipe: Codable, Equatable {
    let id: String
    let name: String
    let methodId: String
    let methodName: String
    let coffee: Double
    let water: Double
    let temperature: Double
    let seconds: Int
    let aliases: [String]
  }

  struct Method {
    let id: String
    let name: String
  }

  let locale: String
  let recipes: [Recipe]
  var personalRecipes: [Recipe]?

  var allRecipes: [Recipe] { recipes + (personalRecipes ?? []) }
  var publicCatalog: Self { Self(locale: locale, recipes: recipes) }

  var methods: [Method] {
    var seen = Set<String>()
    return allRecipes.compactMap {
      seen.insert($0.methodId).inserted ? Method(id: $0.methodId, name: $0.methodName) : nil
    }
  }

  static let bundled: DiscoveryCatalog = {
    let locale = Bundle.main.preferredLocalizations.first ?? "en"
    let path = Bundle.main.privateFrameworksURL?
      .appendingPathComponent("App.framework/flutter_assets/assets/data/seed")
    return path.flatMap { try? loadSeed(at: $0, language: locale) }
      ?? DiscoveryCatalog(locale: locale, recipes: [])
  }()

  // Shortcuts can request entities before Dart has ever run. Use the same
  // public seed files that ship in Flutter's App.framework for this first use.
  static func loadSeed(at directory: URL, language: String) throws -> DiscoveryCatalog {
    struct SeedMethod: Decodable {
      let brewing_method_id: String
      let brewing_method: String
    }
    struct SeedRecipe: Decodable {
      struct Translation: Decodable {
        let locale: String
        let name: String
      }
      let id: String
      let vendor_id: String
      let brewing_method_id: String
      let coffee_amount: Double
      let water_amount: Double
      let water_temp: Double
      let brew_time: Int
      let recipe_localization: [Translation]
    }

    let decoder = JSONDecoder()
    let methods = try decoder.decode([SeedMethod].self,
      from: Data(contentsOf: directory.appendingPathComponent("brewing_methods.json")))
    let seed = try decoder.decode([SeedRecipe].self,
      from: Data(contentsOf: directory.appendingPathComponent("recipes.json")))
    let locale = ["nb": "no", "pt-PT": "pt", "zh-Hans": "zh"][language] ?? language
    let recipes = seed.compactMap { row -> Recipe? in
      let method = row.brewing_method_id
      guard row.vendor_id == "timercoffee",
            row.id.range(of: #"^[0-9]{1,18}\z"#, options: .regularExpression) != nil,
            let label = methods.first(where: { $0.brewing_method_id == method })?.brewing_method,
            let english = row.recipe_localization.first(where: { $0.locale == "en" }) else { return nil }
      let name = row.recipe_localization.first { $0.locale == locale }?.name ?? english.name
      return Recipe(id: row.id, name: name, methodId: method, methodName: label,
                    coffee: row.coffee_amount, water: row.water_amount, temperature: row.water_temp,
                    seconds: row.brew_time, aliases: [english.name])
    }
    return DiscoveryCatalog(locale: locale, recipes: recipes)
  }
}

extension DiscoveryCatalog {
  enum Invalid: Error { case catalog }

  static func decode(_ arguments: Any?) throws -> DiscoveryCatalog {
    guard let arguments, JSONSerialization.isValidJSONObject(arguments) else { throw Invalid.catalog }
    let data = try JSONSerialization.data(withJSONObject: arguments)
    var catalog = try JSONDecoder().decode(Self.self, from: data)
    if catalog.personalRecipes?.isEmpty == true { catalog.personalRecipes = nil }
    try catalog.validate()
    return catalog
  }

  func validate() throws {
    let rows = allRecipes
    guard !locale.isEmpty, Set(rows.map(\.id)).count == rows.count,
          recipes.allSatisfy({ $0.id.range(of: #"^[0-9]{1,18}\z"#, options: .regularExpression) != nil }),
          (personalRecipes ?? []).allSatisfy({
            $0.id.range(of: #"^p_[0-9a-f]{64}\z"#, options: .regularExpression) != nil
          }),
          rows.allSatisfy({
            $0.methodId.range(of: #"^[a-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil &&
            !$0.name.isEmpty && !$0.methodName.isEmpty && $0.coffee > 0 && $0.water > 0 &&
            $0.temperature >= 0 && $0.seconds >= 0
          }) else { throw Invalid.catalog }
  }

  /// Keep every match. "Hoffmann V60" should ask which recipe, never
  /// silently choose a strength, serving size or iced variant.
  func recipes(matching search: String) -> [Recipe] {
    let words = search.words
    return allRecipes.filter {
      let fields = [$0.name, $0.methodId, $0.methodName] + $0.aliases
      return fields.matches(words)
    }
  }

  func methods(matching search: String) -> [Method] {
    let words = search.words
    return methods.filter { [$0.name, $0.id].matches(words) }
  }
}

private extension String {
  var words: [String] {
    folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX"))
      .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
  }
}

private extension Array where Element == String {
  func matches(_ terms: [String]) -> Bool {
    let text = joined(separator: " ").words.joined(separator: " ")
    return terms.allSatisfy { text.contains($0) }
  }
}
