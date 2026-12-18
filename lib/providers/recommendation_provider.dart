import 'dart:convert';
import 'dart:async';

import 'package:coffee_timer/models/bean_recommendation_model.dart';
import 'package:coffee_timer/services/clients/bean_recommendation_client.dart';
import 'package:coffee_timer/utils/app_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lifecycle of the "For You" bean recommendations (plan 017).
///
/// [hidden] covers missing sessions, opt-outs, unavailable picks and errors.
/// Explore can still show public roasters in all of these cases.
enum RecommendationState { idle, loading, ready, hidden }

/// Plan 086: lifecycle of the taste profile on its own screen. Unlike the
/// card, the screen does show an error state (with retry).
enum TasteProfileLoadState { idle, loading, ready, error }

/// Outcome of [RecommendationProvider.setTastePreference].
enum TastePreferenceWriteResult {
  ok,

  /// The server refused: the user already has the maximum number of
  /// adjustments. The change was rolled back.
  limitReached,

  /// Network or server error. The change was rolled back.
  failed,
}

/// Provides the "For You" bean recommendations on Beans → Explore.
///
/// All dependencies are injected so unit tests can fake them; this class
/// never touches `Supabase.instance` directly.
class RecommendationProvider extends ChangeNotifier {
  RecommendationProvider({
    required BeanRecommendationClient client,
    required String? Function() currentUserId,
    required Future<String?> Function(String localeCode) countryCodeLookup,
    required SharedPreferences prefs,
    TasteProfileClient? tasteClient,
    DateTime Function()? clock,
  }) : _client = client,
       _tasteClient =
           tasteClient ??
           (client is TasteProfileClient ? client as TasteProfileClient : null),
       _currentUserId = currentUserId,
       _countryCodeLookup = countryCodeLookup,
       _prefs = prefs,
       _clock = clock ?? DateTime.now {
    final ownerId = _refreshOwner();
    if (ownerId != null && _hasPendingDelete(ownerId)) {
      unawaited(completePendingOptOut());
    }
  }

  static const optOutPrefKey = 'bean_recommendations_opt_out';
  static const pendingDeleteKey = 'bean_recommendations_pending_delete';

  static String optOutKeyFor(String userId) => '$optOutPrefKey.$userId';
  static String pendingDeleteKeyFor(String userId) =>
      '$pendingDeleteKey.$userId';

  static const _lastGenerateKeyPrefix = 'bean_recs_last_generate_';
  static const _cooldownUntilKeyPrefix = 'bean_recs_cooldown_until_';

  /// At most one `generate` edge-function invocation per user per 6 hours.
  /// The server stores nothing for `insufficient_history`, so without this
  /// every visit to Explore would re-invoke the function for those users.
  static const generateThrottle = Duration(hours: 6);

  /// Cooldown when `generate` returned `ok` while the server's stored picks
  /// stayed `stale` (within the server's 1-hour floor).
  static const staleFloorThrottle = Duration(hours: 1);

  /// Short backoff after a transient fetch or generate error or `unknown` status
  /// (e.g. HTTP 429) so reopenings do not hammer without a 6-hour lockout.
  static const failureBackoff = Duration(minutes: 15);

  final BeanRecommendationClient _client;
  final TasteProfileClient? _tasteClient;
  final String? Function() _currentUserId;
  final Future<String?> Function(String localeCode) _countryCodeLookup;
  final SharedPreferences _prefs;
  final DateTime Function() _clock;

  RecommendationPreferenceClient? get _preferencesClient {
    final client = _client;
    return client is RecommendationPreferenceClient
        ? client as RecommendationPreferenceClient
        : null;
  }

  String? _ownerId;
  bool _preferenceKnown = false;
  Future<void>? _preferenceLoad;
  Future<void> _preferenceWrites = Future.value();
  int _preferenceRevision = 0;

  String? _refreshOwner() {
    final owner = _currentUserId();
    if (_ownerId == owner) return owner;
    _ownerId = owner;
    _preferenceKnown = _preferencesClient == null;
    // An older installation opt-out remains a local fallback only. Pending
    // deletions without an initiating account can never be safely replayed.
    _optedOut =
        owner != null &&
        (_prefs.getBool(optOutKeyFor(owner)) ??
            _prefs.getBool(optOutPrefKey) ??
            false);
    _resetRecommendationSession();
    return owner;
  }

  void _resetRecommendationSession() {
    _preferenceLoad = null;
    _preferenceRevision++;
    _clearTasteProfile();
    _items = const [];
    _sessionDismissals.clear();
    _state = _optedOut ? RecommendationState.hidden : RecommendationState.idle;
    _isFirstLoad = false;
    _unavailableStatus = null;
    _lastCountryCode = null;
    _lastGenerateAt = null;
    _lastGenerateStatus = null;
    _lastGenerateFailed = false;
    _decided = false;
    _retryAt = null;
    _loadedUserId = null;
    _loadedLocale = null;
    _inFlight = null;
    _backgroundInFlight = null;
  }

  bool _hasPendingDelete(String owner) =>
      _prefs.getBool(pendingDeleteKeyFor(owner)) == true;

  bool _isOwner(String owner) =>
      !_disposed && _ownerId == owner && _currentUserId() == owner;

  bool get _isActive => _ownerId == _currentUserId();

  bool get preferenceKnown => _isActive && _ownerId != null && _preferenceKnown;

  Future<void> ensurePreferenceLoaded() async {
    // Also called from Settings during build.
    await Future<void>.microtask(() {});
    if (_disposed) return;
    final owner = _refreshOwner();
    final preferencesClient = _preferencesClient;
    if (owner == null || _preferenceKnown || preferencesClient == null) return;
    final inFlight = _preferenceLoad;
    if (inFlight != null) return inFlight;
    final revision = _preferenceRevision;
    final load = () async {
      try {
        final remoteOptedOut = await preferencesClient.fetchOptOut();
        if (!_isOwner(owner) || revision != _preferenceRevision) return;
        final localOptedOut = _prefs.getBool(optOutKeyFor(owner));
        final legacyOptedOut =
            localOptedOut == null && _prefs.getBool(optOutPrefKey) == true;
        _optedOut =
            remoteOptedOut || _hasPendingDelete(owner) || legacyOptedOut;
        _preferenceKnown = true;
        if (_optedOut) _resetRecommendationSession();
        _notify();
        if (_hasPendingDelete(owner)) unawaited(completePendingOptOut());
      } catch (error) {
        AppLogger.warning(
          'Could not load recommendation preference',
          errorObject: error,
        );
      }
    }();
    _preferenceLoad = load;
    await load.whenComplete(() {
      if (identical(_preferenceLoad, load)) _preferenceLoad = null;
    });
  }

  RecommendationState _state = RecommendationState.idle;
  List<BeanRecommendation> _items = const [];
  bool _isFirstLoad = false;
  String? _unavailableStatus;
  String? _lastCountryCode;
  bool _optedOut = false;
  bool _disposed = false;
  Future<void>? _inFlight;
  Future<void>? _backgroundInFlight;
  BeanRecommendationStatus? _lastGenerateStatus;
  DateTime? _lastGenerateAt;
  bool _lastGenerateFailed = false;

  /// Set once the server has decided the state for
  /// [_loadedUserId]/[_loadedLocale]. A missing user or opt-out is not a decision.
  bool _decided = false;
  // A hidden or stale decision can be temporary. Recheck on the first
  // Explore visit at or after this deadline, even for the same locale.
  DateTime? _retryAt;
  String? _loadedUserId;
  String? _loadedLocale;

  /// Stock ids dismissed this session, so a stale-while-revalidate refresh
  /// cannot resurrect them.
  final Set<String> _sessionDismissals = {};

  // Plan 086: the visible, editable taste profile.
  TasteProfile? _tasteProfile;

  /// What the server last confirmed; [_tasteProfile] is this plus any
  /// optimistic writes still in flight.
  TasteProfile? _tasteConfirmed;
  TasteProfileLoadState _tasteProfileState = TasteProfileLoadState.idle;
  Future<void>? _tasteProfileInFlight;

  /// Last queued save per normalized value, including the brew-style selector.
  final Map<String, Future<TastePreferenceWriteResult>> _tasteWrites = {};
  int _tasteEditVersion = 0;

  /// Monotonic counter bumped on every confirmed taste/brew-style edit so an
  /// older in-flight load cannot re-stamp `_decided` or re-apply a throttle
  /// over a newer edit.
  int _tasteInvalidationVersion = 0;

  RecommendationState get state =>
      _isActive ? _state : RecommendationState.hidden;

  /// Unmodifiable view of the current picks.
  List<BeanRecommendation> get items =>
      _isActive ? List.unmodifiable(_items) : const [];

  /// True only while the very first generation for this user is running —
  /// the card shows skeleton rows only then.
  bool get isFirstLoad => _isActive && _isFirstLoad;

  /// `insufficient_history`, `no_supply`, `error`, or null — for later
  /// analytics; never surfaced in the UI.
  String? get unavailableStatus => _isActive ? _unavailableStatus : null;

  /// Last successful country lookup, normalised to a two-letter code.
  /// Unknown until a lookup returns a valid code; lookup failures keep it.
  String? get lastCountryCode => _lastCountryCode;

  static String savedKey(String owner) => 'saved_coffees_v1.$owner';

  List<BeanRecommendation> get savedCoffees {
    final owner = _ownerId;
    if (owner == null || !_isOwner(owner)) return [];
    try {
      final rows = jsonDecode(_prefs.getString(savedKey(owner)) ?? '[]');
      if (rows is List) {
        return rows
            .map(BeanRecommendation.fromJson)
            .whereType<BeanRecommendation>()
            .toList();
      }
    } on FormatException {
      return [];
    }
    return [];
  }

  bool _savingCoffee = false;
  Future<bool> toggleSavedCoffee(BeanRecommendation item) async {
    final owner = _ownerId;
    if (owner == null || !_isOwner(owner) || _savingCoffee) return false;
    _savingCoffee = true;
    try {
      final items = savedCoffees;
      if (items.any((b) => b.stockId == item.stockId)) {
        items.removeWhere((b) => b.stockId == item.stockId);
      } else {
        items.insert(0, item);
      }
      final data = jsonEncode([
        for (final b in items)
          {
            'stock_id': b.stockId,
            'bean_name': b.beanName,
            'roaster_name': b.roasterName,
            'roaster_slug': b.roasterSlug,
            'origin_country_codes': b.originCountryCodes,
          },
      ]);
      final ok = await _prefs.setString(savedKey(owner), data);
      if (!ok) await _prefs.reload();
      if (_isOwner(owner)) notifyListeners();
      return ok;
    } catch (_) {
      await _prefs.reload();
      return false;
    } finally {
      _savingCoffee = false;
    }
  }

  bool get optedOut => !_isActive || _optedOut;

  /// Last generate answer; null before any call or when the call threw.
  BeanRecommendationStatus? get lastGenerateStatus => _lastGenerateStatus;

  /// Start time of the last generate call, from the injected clock.
  DateTime? get lastGenerateAt => _lastGenerateAt;

  /// Whether the last generate call threw (as opposed to a non-ok answer).
  bool get lastGenerateFailed => _lastGenerateFailed;

  /// Only available while suggestions are known to be enabled. A change of
  /// account or an opt-out (even followed by Undo) invalidates old callbacks.
  int? get tasteProfileSession =>
      !_disposed && preferenceKnown && !optedOut ? _preferenceRevision : null;

  TasteProfile? get tasteProfile =>
      tasteProfileSession == null ? null : _tasteProfile;

  TasteProfileLoadState get tasteProfileState =>
      _isActive ? _tasteProfileState : TasteProfileLoadState.idle;

  void _clearTasteProfile() {
    _tasteProfile = null;
    _tasteConfirmed = null;
    _tasteProfileState = TasteProfileLoadState.idle;
    _tasteProfileInFlight = null;
    _tasteWrites.clear();
  }

  /// Loads the taste profile (plan 086). Concurrent calls share one request.
  /// A cached profile is available again only after checking the setting.
  /// On failure the state becomes [TasteProfileLoadState.error].
  Future<void> loadTasteProfile() {
    if (_disposed) return Future.value();
    final owner = _refreshOwner();
    if (preferenceKnown && optedOut) return Future.value();
    final inFlight = _tasteProfileInFlight;
    if (inFlight != null) return inFlight;
    final load = _loadTasteProfile(owner);
    _tasteProfileInFlight = load;
    return load.whenComplete(() {
      if (identical(_tasteProfileInFlight, load)) _tasteProfileInFlight = null;
    });
  }

  Future<void> _loadTasteProfile(String? owner) async {
    final tasteClient = _tasteClient;
    final revision = _preferenceRevision;
    // Cold links bypass Explore. Even on a warm link, another device may
    // have disabled suggestions since the last visit.
    if (owner != null && _preferencesClient != null) {
      _tasteProfileState = TasteProfileLoadState.loading;
      while (_tasteWrites.isNotEmpty) {
        await Future.wait(_tasteWrites.values);
        if (!_isOwner(owner) || revision != _preferenceRevision) return;
      }
      _preferenceKnown = false;
      _notify();
      await ensurePreferenceLoaded();
      if (!_isOwner(owner) || revision != _preferenceRevision) return;
    }
    if (_tasteWrites.isNotEmpty) return;
    if (tasteClient == null || tasteProfileSession == null) {
      _tasteProfileState = TasteProfileLoadState.error;
      _notify();
      return;
    }
    final editVersion = _tasteEditVersion;
    _tasteProfileState = TasteProfileLoadState.loading;
    _notify();
    if (tasteProfileSession != revision) return;
    TasteProfile? profile;
    try {
      profile = await tasteClient.fetchTasteProfile();
    } catch (e, st) {
      AppLogger.error(
        'Failed to load taste profile',
        errorObject: e,
        stackTrace: st,
      );
    }
    if (tasteProfileSession != revision || editVersion != _tasteEditVersion) {
      return;
    }
    if (profile == null) {
      _tasteProfileState = TasteProfileLoadState.error;
    } else {
      _tasteProfile = profile;
      _tasteConfirmed = profile;
      _tasteProfileState = TasteProfileLoadState.ready;
    }
    _notify();
  }

  /// The server applies writes unconditionally. Send changes to the same
  /// value in tap order, keeping the latest selection visible immediately.
  Future<TastePreferenceWriteResult> _queueTasteWrite(
    String userId,
    String key,
    TasteProfile Function(TasteProfile) edit,
    Future<void> Function() save,
  ) async {
    final revision = _preferenceRevision;
    final previous = _tasteWrites[key];
    // A read started before this edit can no longer replace the profile.
    _tasteEditVersion++;
    _tasteProfileInFlight = null;
    _tasteProfileState = TasteProfileLoadState.ready;
    _tasteProfile = edit(_tasteProfile!);

    Future<TastePreferenceWriteResult> send() async {
      if (previous != null) await previous;
      if (tasteProfileSession != revision) {
        return TastePreferenceWriteResult.failed;
      }
      try {
        await save();
      } on TastePreferenceLimitException {
        return TastePreferenceWriteResult.limitReached;
      } catch (e, st) {
        AppLogger.warning(
          'Failed to save taste preference',
          errorObject: e,
          stackTrace: st,
        );
        return TastePreferenceWriteResult.failed;
      }
      if (tasteProfileSession == revision) {
        _tasteConfirmed = edit(_tasteConfirmed!);
        await _invalidateRecommendationsAfterTasteEdit(userId);
      }
      return TastePreferenceWriteResult.ok;
    }

    final write = send();
    _tasteWrites[key] = write;
    _notify();
    try {
      return await write;
    } finally {
      if (identical(_tasteWrites[key], write)) _tasteWrites.remove(key);
    }
  }

  /// Sets (or clears, with null) one taste adjustment. The change shows at
  /// once; once no newer write to the same value is pending, the display
  /// settles on what the server confirmed (so a refusal rolls back to the
  /// last confirmed value). After a successful Never, picks
  /// that match it leave the in-memory suggestions, using the same rules as
  /// the server. Never throws.
  Future<TastePreferenceWriteResult> setTastePreference(
    TasteDimension dimension,
    String value,
    TastePreference? preference,
  ) async {
    final tasteClient = _tasteClient;
    final userId = _currentUserId();
    final profile = tasteProfile;
    final key = dimension.normalize(value);
    if (tasteClient == null ||
        userId == null ||
        profile == null ||
        key.isEmpty) {
      return TastePreferenceWriteResult.failed;
    }
    final previous = profile.preferenceFor(dimension, key);
    if (previous == preference) return TastePreferenceWriteResult.ok;

    final tokenKey = '${dimension.wire}:$key';
    final revision = _preferenceRevision;
    final result = await _queueTasteWrite(
      userId,
      tokenKey,
      (p) => p.withPreference(dimension, key, preference),
      () => tasteClient.setTastePreference(dimension, key, preference),
    );
    // Once no newer write to this value is pending, show what the server
    // holds: a failure rolls back to the last confirmed value, never to an
    // earlier optimistic one.
    if (tasteProfileSession == revision &&
        !_tasteWrites.containsKey(tokenKey)) {
      final current = _tasteProfile;
      final settled = _tasteConfirmed?.preferenceFor(dimension, key);
      if (current != null && current.preferenceFor(dimension, key) != settled) {
        _tasteProfile = current.withPreference(dimension, key, settled);
        _notify();
      }
      if (settled == TastePreference.never) {
        _dropNeverMatches();
      }
    }
    return result;
  }

  /// Sets (or clears to Auto, with null) the user's brew-style preference.
  /// Shows immediately, rolls back to the last server-confirmed value on
  /// failure, and invalidates cached recommendations on success. Never throws.
  Future<TastePreferenceWriteResult> setBrewStylePreference(
    BrewStylePreference? preference,
  ) async {
    final tasteClient = _tasteClient;
    final userId = _currentUserId();
    final profile = tasteProfile;
    if (tasteClient == null || userId == null || profile == null) {
      return TastePreferenceWriteResult.failed;
    }
    if (profile.brewStylePreference == preference) {
      return TastePreferenceWriteResult.ok;
    }

    const tokenKey = 'brew_style';
    final revision = _preferenceRevision;
    final result = await _queueTasteWrite(
      userId,
      tokenKey,
      (p) => p.withBrewStylePreference(preference),
      () => tasteClient.setBrewStylePreference(preference),
    );
    if (tasteProfileSession == revision &&
        !_tasteWrites.containsKey(tokenKey)) {
      final current = _tasteProfile;
      final settled = _tasteConfirmed?.brewStylePreference;
      if (current != null && current.brewStylePreference != settled) {
        _tasteProfile = current.withBrewStylePreference(settled);
        _notify();
      }
    }
    return result;
  }

  Future<void> _invalidateRecommendationsAfterTasteEdit(String userId) async {
    // Invalidate the cached decision, any prior unavailable status (such as
    // `insufficient_history`), and the 6h generate throttle so the next
    // ensureLoaded re-checks get_my_recommendations and can regenerate once
    // eligible (or past the server's 1-hour floor).
    _tasteInvalidationVersion++;
    _decided = false;
    _retryAt = null;
    _unavailableStatus = null;
    await _clearThrottle(userId);
  }

  /// Whether [item] is excluded by [profile]'s `Never` adjustments. Mirrors
  /// `score_stock_for_user` / `get_my_recommendations`: an origin excludes a
  /// bean only when every one of its origins is Never; process and roast by
  /// exact match; flavour on any overlap.
  bool _isExcludedByTasteProfile(
    BeanRecommendation item,
    TasteProfile profile,
  ) {
    final origins = profile.neverValues(TasteDimension.origin);
    final processes = profile.neverValues(TasteDimension.process);
    final roasts = profile.neverValues(TasteDimension.roast);
    final flavors = profile.neverValues(TasteDimension.flavor);
    final itemOrigins = item.originCountryCodes
        .map((c) => c.toUpperCase())
        .toList();
    if (itemOrigins.isNotEmpty && itemOrigins.every(origins.contains)) {
      return true;
    }
    final process = item.processFamily?.toLowerCase();
    if (process != null && processes.contains(process)) return true;
    final roast = item.roastLevel?.toLowerCase();
    if (roast != null && roasts.contains(roast)) return true;
    return item.flavorFamilies.any((f) => flavors.contains(f.toLowerCase()));
  }

  /// Removes picks the current Never adjustments exclude.
  void _dropNeverMatches() {
    final profile = _tasteConfirmed;
    if (profile == null || _items.isEmpty) return;
    final remaining = _items
        .where((i) => !_isExcludedByTasteProfile(i, profile))
        .toList(growable: false);
    if (remaining.length == _items.length) return;
    _items = remaining;
    if (_items.isEmpty) {
      _state = RecommendationState.hidden;
      _unavailableStatus = null;
      _decided = false;
      _retryAt = null;
    }
    _notify();
  }

  /// Called when Explore becomes active. Safe to call repeatedly; concurrent
  /// calls share one in-flight load. Never throws.
  Future<void> ensureLoaded(String localeCode) => _ensureLoaded(localeCode);

  /// Explicitly regenerates picks, bypassing the client throttle and asking
  /// the server for fresh picks. Shares the normal load's gates and guard.
  Future<void> refresh(String localeCode) =>
      _ensureLoaded(localeCode, forceRefresh: true);

  Future<void> _ensureLoaded(
    String localeCode, {
    bool forceRefresh = false,
  }) async {
    if (_disposed) return;
    // Callers may still be building. Everything below can
    // notify listeners synchronously (the gates do), and notifying during a
    // build throws "setState() or markNeedsBuild() called during build".
    // Yield once so the first notification always lands after the build.
    await Future<void>.microtask(() {});
    if (_disposed) return;
    try {
      final userId = _refreshOwner();
      if (userId == null) {
        if (_state != RecommendationState.hidden) _applyHidden();
        return;
      }
      final revision = _preferenceRevision;
      await ensurePreferenceLoaded();
      if (revision != _preferenceRevision) return;
      if (_abortedFor(userId, revision)) {
        if (_isOwner(userId) && _state != RecommendationState.hidden) {
          _applyHidden();
        }
        return;
      }
      final inFlight = _inFlight ?? _backgroundInFlight;
      if (inFlight != null) {
        await inFlight;
        if (_abortedFor(userId, revision)) {
          return;
        }
        // Only continue if a mutation (e.g. taste edit or dismissing the last
        // pick) invalidated _decided while the previous flight was running.
        if (_decided || forceRefresh) return;
      }
      if (!forceRefresh &&
          _decided &&
          _loadedUserId == userId &&
          _loadedLocale == localeCode &&
          (_retryAt == null || _clock().isBefore(_retryAt!)) &&
          (_state == RecommendationState.ready ||
              _state == RecommendationState.hidden)) {
        // Already loaded (or definitively hidden by a server answer) for
        // this user and locale.
        return;
      }
      final load = _load(localeCode, userId, forceRefresh: forceRefresh);
      _inFlight = load;
      await load.whenComplete(() {
        if (identical(_inFlight, load)) _inFlight = null;
      });
    } catch (e, st) {
      AppLogger.error('ensureLoaded failed', errorObject: e, stackTrace: st);
    }
  }

  /// Removes a pick optimistically and notifies the server best-effort. A
  /// failed network call is logged; the item stays removed for this
  /// session. When the last item goes, the state becomes [hidden].
  Future<void> dismiss(String stockId) async {
    if (!_isActive || _optedOut || _disposed) return;
    final owner = _ownerId;
    final remaining = _items
        .where((item) => item.stockId != stockId)
        .toList(growable: false);
    if (remaining.length == _items.length) {
      // Item not present (or already empty); still report server-side.
      await _dismissOnServer(stockId);
      return;
    }
    _items = remaining;
    _sessionDismissals.add(stockId);
    final emptied = _items.isEmpty;
    if (emptied) {
      _state = RecommendationState.hidden;
      _unavailableStatus = null;
      _decided = false;
      _retryAt = null;
    }
    _notify();
    if (emptied && owner != null) {
      await _clearThrottle(owner);
    }
    await _dismissOnServer(stockId);
  }

  /// Fire-and-forget click attribution. Never throws.
  Future<void> logLinkOpened(
    String stockId, {
    String surface = 'for_you_card',
  }) async {
    if (!_isActive || _optedOut || _disposed) return;
    try {
      await _client.logReferredClick(stockId, surface);
    } catch (e, st) {
      AppLogger.warning(
        'Failed to log referred click',
        errorObject: e,
        stackTrace: st,
      );
    }
  }

  /// Opts the user out of recommendations. The preference is persisted
  /// first; `deleteMine()` runs best-effort afterwards (its failure does
  /// not undo the opt-out) and deletes the stored picks, dismissals and
  /// taste-profile adjustments, whose local copy is dropped here too. Re-enabling resets to [RecommendationState.idle]
  /// so the next [ensureLoaded] loads fresh — and clears the current user's
  /// generate-throttle entry: `deleteMine()` erased the server-side picks,
  /// so without the reset the 6-hour client throttle would keep the
  /// re-enabled card empty until the window elapsed.
  ///
  /// With [deferServerDelete] the card can be hidden at once while the
  /// server deletion waits for [completePendingOptOut] — the card's Undo
  /// snackbar uses this so Undo loses nothing. Either way the deletion is
  /// recorded as owed first, so it is retried on the next launch if it never
  /// runs or fails.
  Future<void> setOptedOut(bool value, {bool deferServerDelete = false}) {
    final owner = _refreshOwner();
    if (owner == null) return Future.value();
    return _writePreference(() async {
      if (!_isOwner(owner) || value == _optedOut) return;
      final client = _preferencesClient;
      if (!value && client != null) {
        try {
          await client.setOptOut(false);
        } catch (error) {
          AppLogger.warning(
            'Could not re-enable recommendations',
            errorObject: error,
          );
          return;
        }
      }
      if (!_isOwner(owner)) return;
      _optedOut = value;
      _preferenceKnown = true;
      _resetRecommendationSession();
      await _prefs.setBool(optOutKeyFor(owner), value);
      if (value) {
        await _prefs.setBool(pendingDeleteKeyFor(owner), true);
      } else {
        await _prefs.remove(pendingDeleteKeyFor(owner));
        await _clearThrottle(owner);
      }
      if (!_isOwner(owner)) return;

      _notify();
      if (!value) return;
      if (!deferServerDelete) {
        await _commitPendingOptOut(owner);
      } else if (client != null) {
        try {
          await client.setOptOut(true);
        } catch (error) {
          AppLogger.warning(
            'Could not pause recommendations',
            errorObject: error,
          );
        }
      }
    });
  }

  /// Retains failed or unsent deletes for the account that authorized them.
  Future<void> completePendingOptOut() {
    final owner = _ownerId;
    if (owner == null) return Future.value();
    return _writePreference(() => _commitPendingOptOut(owner));
  }

  Future<void> _writePreference(Future<void> Function() write) {
    return _preferenceWrites = _preferenceWrites.then((_) async {
      try {
        await write();
      } catch (error, stackTrace) {
        AppLogger.error(
          'Could not save recommendation preference',
          errorObject: error,
          stackTrace: stackTrace,
        );
      }
    });
  }

  Future<void> _commitPendingOptOut(String owner) async {
    if (!_isOwner(owner) || !_optedOut || !_hasPendingDelete(owner)) return;
    try {
      await _client.deleteMine();
      if (_isOwner(owner) && _optedOut) {
        await _prefs.remove(pendingDeleteKeyFor(owner));
      }
    } catch (e, st) {
      AppLogger.error(
        'Failed to delete stored recommendations on opt-out',
        errorObject: e,
        stackTrace: st,
      );
    }
  }

  /// One cold load for (user, locale). Never throws; never notifies after
  /// dispose; bails out quietly if the user opted out mid-flight.
  Future<void> _load(
    String localeCode,
    String userId, {
    bool forceRefresh = false,
  }) async {
    final revision = _preferenceRevision;
    final startInvalidationVersion = _tasteInvalidationVersion;
    try {
      _retryAt = null;
      final keepReady =
          !forceRefresh &&
          _state == RecommendationState.ready &&
          _items.isNotEmpty &&
          _loadedUserId == userId &&
          _loadedLocale == localeCode;
      if (!keepReady) {
        _state = RecommendationState.loading;
        _isFirstLoad = false;
        _unavailableStatus = null;
        _notify();
      }

      if (forceRefresh) {
        final (status, fresh) = await _generateAndRefetch(
          localeCode,
          userId,
          forceRefresh: true,
          startInvalidationVersion: startInvalidationVersion,
        );
        if (_abortedFor(userId, revision)) return;
        if (_tasteInvalidationVersion == startInvalidationVersion) {
          _decide(userId, localeCode);
        }
        _applyGenerated(status, fresh);
        return;
      }

      final result = await _client.fetch(locale: localeCode);
      if (_abortedFor(userId, revision)) return;

      if (result == null) {
        if (_tasteInvalidationVersion == startInvalidationVersion) {
          _decide(userId, localeCode);
          _retryAt = _clock().add(failureBackoff);
        }
        _applyHidden(unavailableStatus: 'error');
        return;
      }

      final visible = _filterVisibleItems(result.items);
      if (visible.isNotEmpty) {
        if (_tasteInvalidationVersion == startInvalidationVersion) {
          _decide(userId, localeCode);
        }
        _applyReady(visible);
        if (result.stale) {
          // Stale-while-revalidate: keep showing the old list and refresh
          // in the background. Failure changes nothing.
          _startBackgroundRefresh(localeCode, userId);
        }
        return;
      }

      if (result.hasRecommendations || result.items.isNotEmpty) {
        if (!result.stale) {
          // The server already said "nothing to show right now" (or every
          // returned item was already dismissed/excluded locally) — do not
          // regenerate.
          if (_tasteInvalidationVersion == startInvalidationVersion) {
            _decide(userId, localeCode);
          }
          _applyHidden();
          return;
        }
        // Nothing visible to show and stale: regenerate in the background,
        // staying hidden unless items come back.
        if (_tasteInvalidationVersion == startInvalidationVersion) {
          _decide(userId, localeCode);
        }
        _applyHidden();
        _startBackgroundRefresh(localeCode, userId);
        return;
      }

      // hasRecommendations == false: nothing was ever generated for this
      // user. Skeleton rows while the (slow) first generation runs.
      _isFirstLoad = true;
      _notify();

      final (status, fresh) = await _generateAndRefetch(
        localeCode,
        userId,
        startInvalidationVersion: startInvalidationVersion,
      );
      if (_abortedFor(userId, revision)) return;
      if (_tasteInvalidationVersion == startInvalidationVersion) {
        _decide(userId, localeCode);
      }
      _applyGenerated(status, fresh);
    } catch (e, st) {
      AppLogger.error(
        'Failed to load bean recommendations',
        errorObject: e,
        stackTrace: st,
      );
      if (_abortedFor(userId, revision)) return;
      if (_tasteInvalidationVersion == startInvalidationVersion) {
        _decide(userId, localeCode);
        _retryAt = _clock().add(failureBackoff);
      }
      _applyHidden(unavailableStatus: 'error');
    }
  }

  /// Both first generation and explicit refresh apply the same terminal state.
  void _applyGenerated(
    BeanRecommendationStatus status,
    RecommendationResult? fresh,
  ) {
    final items = _filterVisibleItems(fresh?.items ?? const []);
    if (items.isNotEmpty) {
      _applyReady(items);
    } else {
      _items = const [];
      _applyHidden(
        unavailableStatus: switch (status) {
          BeanRecommendationStatus.insufficientHistory =>
            'insufficient_history',
          BeanRecommendationStatus.noSupply => 'no_supply',
          _ => null,
        },
      );
    }
  }

  // Keep background generation inside the shared guard too: debug mode has
  // no throttle to prevent a manual refresh racing an ongoing revalidation.
  void _startBackgroundRefresh(String localeCode, String userId) {
    final refresh = _backgroundRefresh(localeCode, userId);
    _backgroundInFlight = refresh;
    unawaited(
      refresh.whenComplete(() {
        if (identical(_backgroundInFlight, refresh)) _backgroundInFlight = null;
      }),
    );
  }

  /// Stale-while-revalidate refresh: generate (subject to the throttle) and
  /// fetch again, replacing the items only when fresh ones exist. Never
  /// surfaces errors — on any failure the current state stands.
  Future<void> _backgroundRefresh(String localeCode, String userId) async {
    final revision = _preferenceRevision;
    final startInvalidationVersion = _tasteInvalidationVersion;
    final (_, fresh) = await _generateAndRefetch(
      localeCode,
      userId,
      startInvalidationVersion: startInvalidationVersion,
    );
    if (_abortedFor(userId, revision)) return;
    if (fresh != null) {
      final visible = _filterVisibleItems(fresh.items);
      if (visible.isNotEmpty) {
        _applyReady(visible);
      } else if (_items.isEmpty && _state != RecommendationState.hidden) {
        _applyHidden();
      }
    }
  }

  /// Runs one throttled `generate` + refetch. Returns the terminal generate
  /// status and the fresh result (null unless generate returned ok and the
  /// refetch succeeded). Concurrency is guarded by `_inFlight` /
  /// `_backgroundInFlight`; the 6-hour throttle is recorded only after a
  /// non-stale / terminal server answer so transient failures do not lock out
  /// the user for 6 hours.
  Future<(BeanRecommendationStatus, RecommendationResult?)> _generateAndRefetch(
    String localeCode,
    String userId, {
    bool forceRefresh = false,
    required int startInvalidationVersion,
  }) async {
    final revision = _preferenceRevision;
    final deadline = forceRefresh ? null : _activeThrottleDeadline(userId);
    if (deadline != null) {
      _retryAt = deadline;
      return (BeanRecommendationStatus.unknown, null);
    }
    String? countryCode;
    try {
      countryCode = await _countryCodeLookup(localeCode);
      if (_abortedFor(userId, revision)) {
        return (BeanRecommendationStatus.unknown, null);
      }
      final normalized = countryCode?.toUpperCase();
      _lastCountryCode =
          normalized != null && RegExp(r'^[A-Z]{2}$').hasMatch(normalized)
          ? normalized
          : null;
    } catch (e, st) {
      AppLogger.warning(
        'Country lookup for recommendations failed',
        errorObject: e,
        stackTrace: st,
      );
    }
    if (_abortedFor(userId, revision)) {
      return (BeanRecommendationStatus.unknown, null);
    }
    BeanRecommendationStatus status;
    _lastGenerateAt = _clock();
    _lastGenerateStatus = null;
    _lastGenerateFailed = false;
    try {
      status = await _client.generate(
        locale: localeCode,
        countryCode: countryCode,
        forceRefresh: forceRefresh,
      );
      if (_abortedFor(userId, revision)) return (status, null);
      _lastGenerateStatus = status;
      if (!_abortedFor(userId, revision)) _notify();
    } catch (e, st) {
      if (_abortedFor(userId, revision)) {
        return (BeanRecommendationStatus.unknown, null);
      }
      _lastGenerateFailed = true;
      if (_tasteInvalidationVersion == startInvalidationVersion) {
        await _recordFailureBackoff(userId);
      }
      if (!_abortedFor(userId, revision)) _notify();
      AppLogger.warning(
        'recommend-beans invocation failed',
        errorObject: e,
        stackTrace: st,
      );
      return (BeanRecommendationStatus.unknown, null);
    }
    if (_abortedFor(userId, revision)) return (status, null);
    if (status == BeanRecommendationStatus.unknown) {
      if (_tasteInvalidationVersion == startInvalidationVersion) {
        await _recordFailureBackoff(userId);
      }
      return (status, null);
    }
    if (status != BeanRecommendationStatus.ok) {
      if (_tasteInvalidationVersion == startInvalidationVersion) {
        await _recordFullThrottle(
          userId,
          retryAfter: status == BeanRecommendationStatus.insufficientHistory
              ? generateThrottle
              : null,
        );
      }
      return (status, null);
    }
    try {
      final fresh = await _client.fetch(locale: localeCode);
      if (_abortedFor(userId, revision)) return (status, null);
      if (_tasteInvalidationVersion == startInvalidationVersion) {
        if (fresh != null && fresh.stale) {
          await _recordStaleFloorBackoff(userId);
        } else {
          // Generation succeeded. Retry a failed read without regenerating.
          await _recordFullThrottle(
            userId,
            retryAfter: fresh == null ? failureBackoff : null,
          );
        }
      }
      return (status, fresh);
    } catch (e, st) {
      if (!_abortedFor(userId, revision) &&
          _tasteInvalidationVersion == startInvalidationVersion) {
        await _recordFullThrottle(userId, retryAfter: failureBackoff);
      }
      AppLogger.warning(
        'Refetch after generate failed',
        errorObject: e,
        stackTrace: st,
      );
      return (status, null);
    }
  }

  Future<void> _dismissOnServer(String stockId) async {
    try {
      await _client.dismiss(stockId);
    } catch (e, st) {
      AppLogger.warning(
        'Failed to persist recommendation dismissal',
        errorObject: e,
        stackTrace: st,
      );
    }
  }

  String _throttleKey(String userId) => '$_lastGenerateKeyPrefix$userId';
  String _cooldownUntilKey(String userId) => '$_cooldownUntilKeyPrefix$userId';

  DateTime? _activeThrottleDeadline(String userId) {
    final now = _clock();
    DateTime? deadline;
    final last = _prefs.getInt(_throttleKey(userId));
    if (last != null) {
      final candidate = DateTime.fromMillisecondsSinceEpoch(
        last,
      ).add(generateThrottle);
      if (now.isBefore(candidate)) deadline = candidate;
    }
    final cooldownUntil = _prefs.getInt(_cooldownUntilKey(userId));
    if (cooldownUntil != null) {
      final candidate = DateTime.fromMillisecondsSinceEpoch(cooldownUntil);
      if (now.isBefore(candidate) &&
          (deadline == null || candidate.isAfter(deadline))) {
        deadline = candidate;
      }
    }
    return deadline;
  }

  Future<void> _clearThrottle(String userId) async {
    await _prefs.remove(_throttleKey(userId));
    await _prefs.remove(_cooldownUntilKey(userId));
  }

  Future<void> _recordFullThrottle(
    String userId, {
    Duration? retryAfter,
  }) async {
    final now = _clock();
    _retryAt = retryAfter == null ? null : now.add(retryAfter);
    await _prefs.setInt(_throttleKey(userId), now.millisecondsSinceEpoch);
    await _prefs.remove(_cooldownUntilKey(userId));
  }

  Future<void> _recordStaleFloorBackoff(String userId) async {
    final until = _clock().add(staleFloorThrottle);
    _retryAt = until;
    await _prefs.remove(_throttleKey(userId));
    await _prefs.setInt(
      _cooldownUntilKey(userId),
      until.millisecondsSinceEpoch,
    );
  }

  Future<void> _recordFailureBackoff(String userId) async {
    final until = _clock().add(failureBackoff);
    _retryAt = until;
    await _prefs.setInt(
      _cooldownUntilKey(userId),
      until.millisecondsSinceEpoch,
    );
  }

  List<BeanRecommendation> _filterVisibleItems(List<BeanRecommendation> items) {
    final profile = tasteProfileSession == null ? null : _tasteConfirmed;
    if (_sessionDismissals.isEmpty && profile == null) return items;
    return items
        .where(
          (item) =>
              !_sessionDismissals.contains(item.stockId) &&
              (profile == null || !_isExcludedByTasteProfile(item, profile)),
        )
        .toList(growable: false);
  }

  /// Whether the provider should stop applying results (disposed, or the
  /// user opted out mid-flight — in which case setOptedOut already put the
  /// state where it belongs).
  bool _abortedFor(String owner, int revision) =>
      !_isOwner(owner) ||
      revision != _preferenceRevision ||
      _optedOut ||
      !_preferenceKnown;

  void _decide(String userId, String localeCode) {
    _decided = true;
    _loadedUserId = userId;
    _loadedLocale = localeCode;
  }

  void _applyReady(List<BeanRecommendation> newItems) {
    _items = newItems;
    _state = RecommendationState.ready;
    _isFirstLoad = false;
    _unavailableStatus = null;
    _notify();
  }

  void _applyHidden({String? unavailableStatus}) {
    _state = RecommendationState.hidden;
    _isFirstLoad = false;
    _unavailableStatus = unavailableStatus;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
