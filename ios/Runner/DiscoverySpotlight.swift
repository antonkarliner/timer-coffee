import AppIntents
import CoreSpotlight
import Foundation

@available(iOS 18, macOS 15, *)
extension CoffeeRecipe: IndexedEntity {
  var attributeSet: CSSearchableItemAttributeSet {
    let attributes = defaultAttributeSet
    attributes.title = recipe.name
    attributes.contentDescription = recipe.methodName
    attributes.keywords = recipe.aliases + [recipe.methodId, recipe.methodName]
    return attributes
  }
}

@available(iOS 18, macOS 15, *)
extension BrewingMethod: IndexedEntity {
  var attributeSet: CSSearchableItemAttributeSet {
    let attributes = defaultAttributeSet
    attributes.title = method.name
    attributes.keywords = [method.id]
    return attributes
  }
}

/// Siri can query before Dart starts. The public snapshot has no recipe
/// names or identifiers from the user's library. A random revision pairs it
/// with its protected file so a partial write never revives older recipes.
@available(iOS 16, macOS 13, *)
@MainActor
final class DiscoveryStore {
  #if os(iOS)
  static let shared = DiscoveryStore(
    url: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("discovery-v1.json"),
    publish: DiscoveryIndex().publish
  )
  #endif

  private struct Snapshot: Codable {
    let catalog: DiscoveryCatalog
    let personalRevision: UUID?
    var indexed: Bool
  }

  private struct ProtectedRecipes: Codable {
    let revision: UUID
    let recipes: [DiscoveryCatalog.Recipe]
  }

  private let url: URL
  private var personalURL: URL { url.appendingPathExtension("personal") }
  private let publish: (DiscoveryCatalog, Bool) async throws -> Bool
  private var snapshot: Snapshot?
  private var pending: Task<Void, Error>?
  private var generation = 0

  init(url: URL, publish: @escaping (DiscoveryCatalog, Bool) async throws -> Bool) {
    self.url = url
    self.publish = publish
    try? loadSnapshot()
  }

  private func loadSnapshot() throws {
    guard snapshot == nil else { return }
    let data: Data
    do { data = try Data(contentsOf: url) }
    catch CocoaError.fileReadNoSuchFile where !FileManager.default.fileExists(atPath: personalURL.path) {
      return
    }
    let saved = try JSONDecoder().decode(Snapshot.self, from: data)
    guard saved.catalog.personalRecipes == nil else { throw DiscoveryCatalog.Invalid.catalog }
    try saved.catalog.validate()
    snapshot = saved
  }

  private var publicCatalog: DiscoveryCatalog { snapshot?.catalog ?? .bundled }

  // Read through file protection on every query. A lock must also hide
  // personal entries in a running process, without erasing them on disk.
  var catalog: DiscoveryCatalog { (try? readCatalog()) ?? publicCatalog }

  private func readCatalog() throws -> DiscoveryCatalog {
    // The first request may have arrived before the device's first unlock.
    try loadSnapshot()
    var current = publicCatalog
    if let revision = snapshot?.personalRevision {
      let data = try Data(contentsOf: personalURL)
      let saved = try JSONDecoder().decode(ProtectedRecipes.self, from: data)
      guard revision == saved.revision else { throw DiscoveryCatalog.Invalid.catalog }
      current.personalRecipes = saved.recipes
      try current.validate()
    }
    return current
  }

  private func save(_ state: Snapshot) throws {
    snapshot = state
    try JSONEncoder().encode(state).write(to: url, options: .atomic)
  }

  private func replace(_ catalog: DiscoveryCatalog) throws {
    let revision = catalog.personalRecipes == nil ? nil : UUID()
    let state = Snapshot(catalog: catalog.publicCatalog, personalRevision: revision, indexed: false)
    if let revision, let recipes = catalog.personalRecipes {
      try save(state)
      let data = try JSONEncoder().encode(ProtectedRecipes(revision: revision, recipes: recipes))
      try data.write(to: personalURL, options: [.atomic, .completeFileProtection])
    } else {
      // Attempt both operations, including when a previous run lost just
      // the public cache. A missing file already satisfies the purge.
      let saved = Result { try save(state) }
      do { try FileManager.default.removeItem(at: personalURL) }
      catch CocoaError.fileNoSuchFile {}
      try saved.get()
    }
  }

  func refresh(_ replacement: DiscoveryCatalog? = nil) async throws {
    try await enqueue(replacement).value
  }

  // Accept updates synchronously in channel order. Entity lookups reflect
  // revocation immediately, even while a previous Spotlight write is pending.
  func enqueue(_ replacement: DiscoveryCatalog? = nil, clearPersonal: Bool = false) -> Task<Void, Error> {
    let next: DiscoveryCatalog
    if clearPersonal {
      try? loadSnapshot()
      next = publicCatalog
    } else if let replacement {
      if snapshot?.indexed == true, replacement == (try? readCatalog()) {
        return Task {}
      }
      next = replacement
    } else {
      // A locked or unavailable cache is not an authoritative empty catalog.
      do { next = try readCatalog() }
      catch { return Task { throw error } }
    }

    generation += 1
    let ticket = generation
    let prior = pending
    let saved = Result {
      if replacement == nil, !clearPersonal, var existing = snapshot {
        // A Spotlight rebuild never rewrites the protected cache.
        existing.indexed = false
        try save(existing)
      } else {
        try replace(next)
      }
    }
    let task = Task {
      _ = await prior?.result
      if case .failure(let error) = saved {
        // Even a nonempty replacement may revoke previously indexed recipes.
        // Purge them on a failed write and preserve the save error for retry.
        if replacement != nil || clearPersonal { _ = try? await publish(next.publicCatalog, true) }
        throw error
      }
      if try await publish(next, clearPersonal), ticket == generation, !clearPersonal,
         var state = snapshot {
        state.indexed = true
        try save(state)
      }
    }
    pending = task
    return task
  }
}

@available(iOS 16, macOS 13, *)
@MainActor
private final class DiscoveryIndex: NSObject, CSSearchableIndexDelegate {
  private let target = CSSearchableIndex(name: "timer.coffee.catalog")
  private let personal = CSSearchableIndex(name: "timer.coffee.personal", protectionClass: .complete)

  override init() {
    super.init()
    target.indexDelegate = self
    personal.indexDelegate = self
  }

  func publish(_ catalog: DiscoveryCatalog, clearPersonal: Bool) async throws -> Bool {
    CoffeeShortcuts.updateAppShortcutParameters()
    guard #available(iOS 18, macOS 15, *) else { return false }
    // Always request deletion, even if indexing is currently disabled or the
    // app's cache was evicted. The caller retries failed deletions.
    try await personal.deleteAppEntities(ofType: CoffeeRecipe.self)
    try await personal.deleteAppEntities(ofType: BrewingMethod.self)
    guard !clearPersonal, CSSearchableIndex.isIndexingAvailable() else { return false }

    try await target.deleteAppEntities(ofType: CoffeeRecipe.self)
    try await target.deleteAppEntities(ofType: BrewingMethod.self)
    let methods = catalog.publicCatalog.methods
    if !catalog.recipes.isEmpty {
      try await target.indexAppEntities(catalog.recipes.map(CoffeeRecipe.init))
      try await target.indexAppEntities(methods.map(BrewingMethod.init))
    }
    if let recipes = catalog.personalRecipes {
      try await personal.indexAppEntities(recipes.map(CoffeeRecipe.init))
      let publicIDs = Set(methods.map(\.id))
      let additional = catalog.methods.filter { !publicIDs.contains($0.id) }
      if !additional.isEmpty {
        try await personal.indexAppEntities(additional.map(BrewingMethod.init))
      }
    }
    return true
  }

  nonisolated func searchableIndex(
    _ searchableIndex: CSSearchableIndex,
    reindexAllSearchableItemsWithAcknowledgementHandler acknowledge: @escaping () -> Void
  ) {
    Task {
      try? await DiscoveryStore.shared.refresh()
      acknowledge()
    }
  }

  nonisolated func searchableIndex(
    _ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String],
    acknowledgementHandler acknowledge: @escaping () -> Void
  ) {
    // Core Spotlight identifiers are opaque. The entire catalog is small.
    self.searchableIndex(searchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler: acknowledge)
  }
}

#if compiler(>=6.4)
@available(iOS 27, macOS 27, *)
extension RecipeQuery: IndexedEntityQuery {
  func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
    try await DiscoveryStore.shared.refresh()
  }

  func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
    try await DiscoveryStore.shared.refresh()
  }
}

@available(iOS 27, macOS 27, *)
extension MethodQuery: IndexedEntityQuery {
  func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
    try await DiscoveryStore.shared.refresh()
  }

  func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
    try await DiscoveryStore.shared.refresh()
  }
}
#endif
