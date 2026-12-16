import Foundation
import AppIntents

// The macOS test executable never touches an app cache or live index.
extension DiscoveryStore {
  static let testURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  static let shared = DiscoveryStore(url: testURL) { _, _ in true }
}

@main
struct Tests {
  @MainActor
  static func main() async throws {
    let queue = DiscoveryLaunch.shared
    _ = try await OpenBrewDiary().perform()
    var signals = 0
    queue.notify = { signals += 1 }
    let intent = OpenCoffeeRecipe()
    let catalog = try DiscoveryCatalog.loadSeed(at: URL(fileURLWithPath: "assets/data/seed"), language: "en")
    defer {
      try? FileManager.default.removeItem(at: DiscoveryStore.testURL)
      try? FileManager.default.removeItem(at: DiscoveryStore.testURL.appendingPathExtension("personal"))
    }
    try await DiscoveryStore.shared.refresh(catalog)
    let matches = catalog.recipes.filter { $0.id == "105" }.map(CoffeeRecipe.init)
    precondition(catalog.methods.count == Set(catalog.recipes.map(\.methodId)).count)
    precondition(catalog.recipes.count > 40)
    let method = BrowseMethod()
    method.target = BrewingMethod(method: catalog.methods.first { $0.id == "v60" }!)
    precondition(matches.map(\.id) == ["105"])
    intent.target = matches[0]
    _ = try await intent.perform()
    precondition(signals == 1)
    precondition(queue.takeLaunch() as? [String: String] == ["action": "diary", "source": "app_intent"])
    precondition(queue.takeLaunch() as? [String: String] == ["action": "recipe", "id": "105", "source": "app_intent"])
    precondition(queue.takeLaunch() == nil)
    _ = try await method.perform()
    _ = try await OpenFavorites().perform()
    _ = try await OpenCoffeeBeans().perform()
    _ = try await BrewAgain().perform()
    precondition(queue.takeLaunch() as? [String: String] == ["action": "method", "id": "v60", "source": "app_intent"])
    for action in ["favorites", "beans", "again"] {
      precondition(queue.takeLaunch() as? [String: String] == ["action": action, "source": "app_intent"])
    }
    precondition(queue.takeLaunch() == nil)
    precondition(CoffeeShortcuts.appShortcuts.count == 5)
    print("Cold and warm intent delivery passed")
    let french = try DiscoveryCatalog.loadSeed(at: URL(fileURLWithPath: "assets/data/seed"), language: "fr")
    precondition(catalog.recipes(matching: "Hoffmann V60").count > 1)
    precondition(french.recipes(matching: "one cup").map(\.id) == ["105"])
    precondition(catalog.methods(matching: "V-60").map(\.id) == ["v60"])
    precondition(catalog.recipes(matching: "unknown recipe").isEmpty)
    let seed = try JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as! [String: Any]
    let decoded = try DiscoveryCatalog.decode(seed)
    precondition(decoded == catalog)
    var recipe = (seed["recipes"] as! [[String: Any]])[0]
    recipe["id"] = "private-123"
    let rejected = try? DiscoveryCatalog.decode(["locale": "en", "recipes": [recipe]])
    precondition(rejected == nil)
    let empty = try DiscoveryCatalog.decode(["locale": "fr", "recipes": []])

    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var publishes = [DiscoveryCatalog]()
    let store = DiscoveryStore(url: file) { snapshot, _ in
      publishes.append(snapshot)
      if publishes.count == 1 { throw CocoaError(.fileWriteUnknown) }
      return true
    }
    do {
      try await store.refresh(catalog)
      preconditionFailure("Index failure must be propagated")
    } catch {}
    try await store.refresh(catalog)
    try await store.refresh(catalog)
    try await store.refresh(french)
    try await store.refresh()
    try await store.refresh(empty)
    precondition(publishes == [catalog, catalog, french, french, empty])
    let reload = DiscoveryStore(url: file) { _, _ in preconditionFailure("Unchanged snapshot") }
    precondition(reload.catalog == empty)
    try await reload.refresh(empty)
    print("Seed decoding, disambiguation, retry, locale, reindex and clear passed")
    let recipeEntity = matches[0]
    let details = GetRecipeDetails()
    details.recipe = recipeEntity
    let detail = try await details.perform().value!
    precondition(detail.coffee == 15 && detail.water == 250 && detail.temperature == 95 && detail.seconds == 180)
    let amounts = CalculateBrewAmounts()
    amounts.recipe = recipeEntity
    amounts.coffee = 20
    let scaled = try await amounts.perform().value!
    precondition(scaled.coffee == 20 && scaled.water == 333.3)
    let open = OpenRecipeWithDose()
    open.recipe = recipeEntity
    open.coffee = 19.5
    _ = try await open.perform()
    let launch = queue.takeLaunch()!
    precondition(launch["id"] as? String == "105" && launch["coffee"] as? Double == 19.5)
    for invalid in [0.0, -1.0, 1000.1, .infinity, .nan] {
      amounts.coffee = invalid
      do {
        _ = try await amounts.perform()
        preconditionFailure("Invalid dose")
      } catch {}
      open.coffee = invalid
      do {
        _ = try await open.perform()
        preconditionFailure("Invalid dose")
      } catch {}
    }
    precondition(queue.takeLaunch() == nil)
    print("Structured recipe, scaled amounts and invalid dose handling passed")
    #if compiler(>=6.4)
    if #available(macOS 27, *) {
      let assistant = AssistantOpenCatalogItem()
      assistant.target = .recipe(recipeEntity)
      _ = try await assistant.perform()
      precondition(queue.takeLaunch()?["id"] as? String == "105")
      assistant.target = .method(method.target)
      _ = try await assistant.perform()
      precondition(queue.takeLaunch()?["id"] as? String == "v60")
      print("Assistant catalog recipe and method actions passed")
    }
    #endif
    try await checkPersonal(seed: seed, catalog: catalog)
  }

  @MainActor
  static func checkPersonal(seed: [String: Any], catalog: DiscoveryCatalog) async throws {
    let store = DiscoveryStore.shared
    let file = DiscoveryStore.testURL
    let protectedFile = file.appendingPathExtension("personal")
    let id = "p_" + String(repeating: "a1", count: 32)
    var recipe = (seed["recipes"] as! [[String: Any]])[0]
    recipe["name"] = "Secret Breakfast"
    recipe["aliases"] = ["Secret Alias"]
    recipe["coffee"] = 20
    recipe["water"] = 300
    recipe["methodId"] = "v60"

    var update = seed
    for invalid in ["123", "raw-id", id.uppercased(), id + "\n", String(id.dropLast()), id + "a"] {
      recipe["id"] = invalid
      update["personalRecipes"] = [recipe]
      precondition((try? DiscoveryCatalog.decode(update)) == nil)
    }
    recipe["id"] = id
    update["personalRecipes"] = [recipe, recipe]
    precondition((try? DiscoveryCatalog.decode(update)) == nil)
    precondition((try? DiscoveryCatalog.decode(["locale": "en", "recipes": [recipe]])) == nil)
    update["personalRecipes"] = [recipe]
    let combined = try DiscoveryCatalog.decode(update)
    precondition(combined.publicCatalog == catalog)
    try await store.refresh(combined)
    let raw = try String(contentsOf: file, encoding: .utf8)
    precondition(!raw.contains(id) && !raw.contains("Secret"))
    let cold = DiscoveryStore(url: file) { _, _ in true }
    precondition(cold.catalog == combined)

    // Simulate unavailable file protection, then unlock without a restart.
    let moved = file.appendingPathExtension("locked")
    try FileManager.default.moveItem(at: protectedFile, to: moved)
    defer { try? FileManager.default.removeItem(at: moved) }
    precondition(cold.catalog == catalog)
    do {
      try await cold.refresh()
      preconditionFailure("An unreadable cache must not trigger a destructive reindex")
    } catch {}
    try FileManager.default.moveItem(at: moved, to: protectedFile)
    precondition(cold.catalog == combined)

    try FileManager.default.moveItem(at: file, to: moved)
    let beforeUnlock = DiscoveryStore(url: file) { _, _ in preconditionFailure("Incomplete cache") }
    do {
      try await beforeUnlock.refresh()
      preconditionFailure("An unreadable public cache must not trigger a destructive reindex")
    } catch {}
    try FileManager.default.moveItem(at: moved, to: file)
    precondition(beforeUnlock.catalog == combined)

    let query = RecipeQuery()
    let resolved = try await query.entities(for: [id])
    let search = try await query.entities(matching: "secret alias")
    let suggestions = try await query.suggestedEntities()
    precondition(resolved.count == 1 && search.map(\.id) == [id] && suggestions.last?.id == id)
    let find = FindCoffeeRecipes()
    find.search = "secret breakfast"
    let results = try await find.perform().value!
    precondition(results.map(\.id) == [id])
    let old = resolved[0]
    let details = GetRecipeDetails()
    details.recipe = old
    let amounts = CalculateBrewAmounts()
    amounts.recipe = old
    amounts.coffee = 18
    let dose = OpenRecipeWithDose()
    dose.recipe = old
    dose.coffee = 18
    let open = OpenCoffeeRecipe()
    open.target = old
    let queue = DiscoveryLaunch.shared
    _ = try await open.perform()
    precondition(queue.takeLaunch()?["id"] as? String == id)
    _ = try await dose.perform()
    let payload = queue.takeLaunch()!
    precondition(payload["id"] as? String == id && payload["coffee"] as? Double == 18)

    recipe["name"] = "Revised Breakfast"
    recipe["water"] = 400
    update["personalRecipes"] = [recipe]
    let revised = try DiscoveryCatalog.decode(update)
    try await store.refresh(revised)
    let detail = try await details.perform().value!
    let scaled = try await amounts.perform().value!
    precondition(detail.name == "Revised Breakfast" && detail.water == 400 && scaled.water == 360)
    #if compiler(>=6.4)
    if #available(macOS 27, *) {
      let assistant = AssistantOpenCatalogItem()
      assistant.target = .recipe(old)
      _ = try await assistant.perform()
      precondition(queue.takeLaunch()?["id"] as? String == id)
    }
    #endif

    // A public-only snapshot means deletion, even without an explicit opt-out.
    try await store.refresh(catalog)
    let removed = try await query.entities(for: [id])
    precondition(removed.isEmpty)
    do { _ = try await details.perform(); preconditionFailure("Removed details") } catch {}
    try await store.refresh(revised)
    let clear = store.enqueue(clearPersonal: true)
    precondition(store.catalog == catalog)
    try await clear.value
    precondition(!FileManager.default.fileExists(atPath: protectedFile.path))
    do { _ = try await details.perform(); preconditionFailure("Disabled details") } catch {}
    do { _ = try await amounts.perform(); preconditionFailure("Disabled calculation") } catch {}
    do { _ = try await open.perform(); preconditionFailure("Disabled recipe") } catch {}
    do { _ = try await dose.perform(); preconditionFailure("Disabled dose") } catch {}
    #if compiler(>=6.4)
    if #available(macOS 27, *) {
      let assistant = AssistantOpenCatalogItem()
      assistant.target = .recipe(old)
      do { _ = try await assistant.perform(); preconditionFailure("Disabled assistant recipe") } catch {}
    }
    #endif
    precondition(queue.takeLaunch() == nil)
    let kept = try await query.entities(for: ["105", id])
    precondition(kept.map(\.id) == ["105"])
    print("Opaque IDs, cache separation, locked reads, current actions and revocation passed")

    var history = [Bool]()
    let serial = DiscoveryStore(url: file) { state, clearing in
      await Task.yield()
      history.append(clearing)
      if clearing {
        precondition(state == catalog)
        if history.count == 2 { throw CocoaError(.fileWriteUnknown) }
      }
      return true
    }
    let publish = serial.enqueue(combined)
    let purge = serial.enqueue(clearPersonal: true)
    try await publish.value
    do { try await purge.value; preconditionFailure("Purge failure must propagate") } catch {}
    precondition(serial.catalog == catalog)
    let restarted = DiscoveryStore(url: file) { _, clearing in
      history.append(clearing)
      return true
    }
    precondition(restarted.catalog == catalog)
    try await restarted.enqueue(clearPersonal: true).value
    try await restarted.refresh(catalog)
    precondition(history == [false, true, true, false])
    print("Ordered publication, purge retries after restart and public retention passed")

    // Force an atomic write failure while replacing two recipes with one.
    var hidden = recipe
    hidden["id"] = "p_" + String(repeating: "b2", count: 32)
    update["personalRecipes"] = [recipe, hidden]
    history.removeAll()
    try await restarted.refresh(DiscoveryCatalog.decode(update))
    try FileManager.default.removeItem(at: protectedFile)
    try FileManager.default.createDirectory(at: protectedFile, withIntermediateDirectories: false)
    do {
      try await restarted.refresh(revised)
      preconditionFailure("A failed nonempty replacement must be retried")
    } catch {}
    precondition(history == [false, true] && restarted.catalog == catalog)
    try FileManager.default.removeItem(at: protectedFile)
    try await restarted.refresh(revised)
    precondition(history == [false, true, false] && restarted.catalog == revised)
    print("Failed nonempty replacement purges stale results and retries successfully")
  }
}
