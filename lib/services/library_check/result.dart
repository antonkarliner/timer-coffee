enum LibraryKind { current, legacy }

typedef LibraryCounts = ({
  int schema,
  int personal,
  int catalog,
  int v60,
  int? bags,
  int? brews,
  int? matches,
});

class LibraryResult {
  const LibraryResult(this.kind, {this.exists = true, this.counts});

  final LibraryKind kind;
  final bool exists;
  // Null means the file could not be read, never a successful zero count.
  final LibraryCounts? counts;
}

// The token binds a restore to the exact additions shown for this destination.
typedef RecoveryPreview = ({String text, String? token, bool applied});

typedef MemberRecovery = ({
  String owner,
  bool includePrivateRows,
  Set<String> pendingDeletions,
});
