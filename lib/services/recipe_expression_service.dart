import '../constants/scalable_units.dart';
import '../models/brew_step_model.dart';

enum RecipeStepKind { preparation, brew }

enum RecipeAmountResolutionReason {
  exactTotalCoffee,
  exactTotalWater,
  coffeeKeyword,
  waterKeyword,
  keywordTie,
  brewDefaultWater,
  preparationCleanScoreCoffee,
  preparationCleanScoreWater,
  preparationAmbiguous,
  skippedInsideExpression,
  skippedInsidePlaceholder,
  skippedRateContext,
  skippedBelowMinimum,
  skippedNoBaseAmount,
  preparationDoseCoffee,
  preparationDoseWater,
  coffeeBoundWater,
}

/// One recognized amount. Contains no step text.
class RecipeAmountResolution {
  final int start;
  final int end;

  /// UTF-16 offsets into the description passed to the converter, end-exclusive.
  final int originalStart;
  final int originalEnd;
  final double value;
  final String unit;
  final bool isRange;
  final String? placeholder;
  final RecipeAmountResolutionReason reason;

  /// False for ranges (original text). For singles, true when the range pass
  /// changed the text; offsets then refer to that intermediate text.
  final bool offsetsInRangeSubstitutedText;

  const RecipeAmountResolution({
    required this.start,
    required this.end,
    required this.originalStart,
    required this.originalEnd,
    required this.value,
    required this.unit,
    required this.isRange,
    required this.placeholder,
    required this.reason,
    required this.offsetsInRangeSubstitutedText,
  });
}

class RecipeExpressionIssue {
  final String code;
  final String message;
  final bool isBlocking;

  /// The amount text this issue refers to (e.g. "15g"), when applicable.
  final String? amount;

  const RecipeExpressionIssue({
    required this.code,
    required this.message,
    this.isBlocking = true,
    this.amount,
  });
}

class RecipeExpressionStepResult {
  final BrewStepModel originalStep;
  final BrewStepModel step;
  final String previewDescription;
  final List<RecipeExpressionIssue> issues;

  const RecipeExpressionStepResult({
    required this.originalStep,
    required this.step,
    required this.previewDescription,
    required this.issues,
  });

  bool get changed => originalStep.description != step.description;
  bool get hasBlockingIssues => issues.any((issue) => issue.isBlocking);
}

class RecipeExpressionProcessingResult {
  final List<BrewStepModel> steps;
  final List<RecipeExpressionStepResult> stepResults;

  const RecipeExpressionProcessingResult({
    required this.steps,
    required this.stepResults,
  });

  List<RecipeExpressionIssue> get issues =>
      stepResults.expand((result) => result.issues).toList();

  bool get hasBlockingIssues =>
      stepResults.any((result) => result.hasBlockingIssues);

  bool get hasChanges => stepResults.any((result) => result.changed);
}

class _ConversionResult {
  final String description;
  final List<RecipeExpressionIssue> issues;

  const _ConversionResult({required this.description, required this.issues});
}

class _ResolvedPlaceholder {
  /// Null means the amount could not be assigned and must stay unconverted.
  final String? placeholder;
  final RecipeExpressionIssue? issue;

  final RecipeAmountResolutionReason reason;

  const _ResolvedPlaceholder({
    this.placeholder,
    this.issue,
    required this.reason,
  });
}

class RecipeExpressionService {
  // Plan 043 Phase 4 / plan 080 D4: preparation coffee-vs-water dose bound.
  static const double coffeeDoseBoundFactor = 1.5;

  static const String finalCoffeeAmount = 'final_coffee_amount';
  static const String finalWaterAmount = 'final_water_amount';
  static const String coffeeAmount = 'coffee_amount';
  static const String waterAmount = 'water_amount';

  static final List<String> _unitsByLength = scalableUnits.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  static final String _unitPattern = _unitsByLength
      .map(RegExp.escape)
      .join('|');

  static const String _numberPattern = r'[0-9٠-٩۰-۹]+(?:[\.,][0-9٠-٩۰-۹]+)?';

  static final RegExp _amountRangeRegex = RegExp(
    '($_numberPattern)\\s*[-–—]\\s*($_numberPattern)\\s*($_unitPattern)'
    r'(?=$|[\s,.;:!?\)\]/]|\b)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _amountRegex = RegExp(
    '($_numberPattern)\\s*($_unitPattern)'
    r'(?=$|[\s,.;:!?\)\]/-]|\b)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _expressionRegex = RegExp(
    r'\(\s*([0-9]+(?:\.[0-9]+)?)\s*(?:x|×)\s*<'
    r'(final_coffee_amount|final_water_amount|coffee_amount|water_amount)'
    r'>\s*\)([^\s<>().,;:!?\-–—]*)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _canonicalExpressionRegex = RegExp(
    r'\(\s*([0-9]+(?:\.[0-9]+)?)\s*(?:x|×)\s*<'
    r'(final_coffee_amount|final_water_amount)'
    r'>\s*\)([^\s<>().,;:!?\-–—]*)',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _wordCharacterRegex = RegExp(
    r'[\p{L}\p{N}]',
    unicode: true,
  );
  static final RegExp _wordBoundaryKeywordRegex = RegExp(
    r'\p{Script=Latin}|\p{Script=Cyrillic}|\p{Script=Greek}',
    unicode: true,
  );

  static final RegExp _placeholderRegex = RegExp(r'<([^>]+)>');
  static final RegExp _knownPlaceholderRegex = RegExp(
    r'<(final_coffee_amount|final_water_amount|coffee_amount|water_amount)>',
    caseSensitive: false,
  );
  static final RegExp _danglingMultiplierRegex = RegExp(
    r'(?:^|[(\s])[\d.]+\s*(?:x|×)\s*(?=$|[),.;:]|\s)',
    caseSensitive: false,
  );
  static final RegExp _rateContextRegex = RegExp(
    r'^\s*(?:/|per\b|each\b|every\b)',
    caseSensitive: false,
  );

  static const Set<String> _coffeeContextKeywords = {
    'coffee',
    'grounds',
    'beans',
    'dose',
    'café',
    'cafe',
    'kaffee',
    'koffie',
    'caffè',
    'caffe',
    'кофе',
    'кава',
    'قهوة',
    'قهوه',
    'kahve',
    '커피',
    'コーヒー',
    '咖啡',
    'kawa',
  };

  static const Set<String> _waterContextKeywords = {
    'water',
    'pour',
    'bloom',
    'rinse',
    'prewet',
    'pre-wet',
    'eau',
    // Plural; the short-keyword trailing boundary rejects it inside "eau".
    'eaux',
    'wasser',
    'acqua',
    'agua',
    'apă',
    'вода',
    'воды',
    'воду',
    'води',
    'ماء',
    'آب',
    'su',
    // Turkish inflects "su" with a buffer "y" (suyu, suya, suyla, suyun,
    // suyunu, suyundan, suyuyla …). The short-keyword trailing boundary
    // rejects those inside "su", so the stems are listed; as 4+ rune keywords
    // they match as prefixes and cover the longer forms. "suda"/"sudan" are
    // left out: they collide with Indonesian "sudah" and "Sudan" (Rume).
    'suyu',
    'suya',
    'suyla',
    '물',
    'お湯',
    '水',
    '水量',
    'woda',
  };

  static Map<String, dynamic> getCleanestMultiplier(
    double value,
    double coffeeAmount,
    double waterAmount,
  ) {
    final coffeeMult = value / coffeeAmount;
    final waterMult = value / waterAmount;
    final coffeeCleanScore = calculateCleanScore(coffeeMult);
    final waterCleanScore = calculateCleanScore(waterMult);
    if (coffeeCleanScore > waterCleanScore) {
      return {
        'multiplier': coffeeMult,
        'type': 'coffee',
        'formatted': formatMultiplier(coffeeMult),
      };
    }
    return {
      'multiplier': waterMult,
      'type': 'water',
      'formatted': formatMultiplier(waterMult),
    };
  }

  static double calculateCleanScore(double number) {
    if ((number - number.round()).abs() < 0.01) {
      return 100 - (number - number.round()).abs() * 100;
    }
    const simpleRatios = [
      0.06,
      0.08,
      0.1,
      0.12,
      0.16,
      0.2,
      0.24,
      0.25,
      0.33,
      0.4,
      0.5,
      0.67,
      0.75,
      1.25,
      1.33,
      1.5,
      1.67,
      1.75,
      2.5,
      3.5,
    ];
    for (final ratio in simpleRatios) {
      if ((ratio - number).abs() < 0.01) {
        return 90 - (ratio - number).abs() * 100;
      }
    }
    final decimalPlaces = number.toString().split('.').length > 1
        ? number.toString().split('.')[1].length
        : 0;
    return 80 - (decimalPlaces * 10);
  }

  static String formatMultiplier(double multiplier) {
    if (multiplier.round() >= 1 &&
        (multiplier - multiplier.round()).abs() < 0.01) {
      return multiplier.round().toString();
    }
    return multiplier.toStringAsFixed(4).replaceAll(RegExp(r'\.?0+$'), '');
  }

  static String convertExpressionsToNumericValues(
    String description,
    double coffeeAmount,
    double waterAmount,
  ) {
    return renderDescription(
      description,
      coffeeAmount: coffeeAmount,
      waterAmount: waterAmount,
      compact: true,
    );
  }

  static String convertNumericValuesToExpressions(
    String description,
    double coffeeAmount,
    double waterAmount, [
    Object? _,
  ]) {
    return _convertNumericValuesToExpressionsDetailed(
      description: description,
      kind: RecipeStepKind.brew,
      coffeeAmount: coffeeAmount,
      waterAmount: waterAmount,
    ).description;
  }

  /// Explains the same conversion used when saving, without retaining text.
  ///
  /// Offsets are UTF-16 string offsets, end-exclusive. Ranges use the original
  /// description; singles use the range-substituted intermediate text when
  /// [RecipeAmountResolution.offsetsInRangeSubstitutedText] is true.
  /// Ranges left literal in the first pass may also yield a single upper-bound
  /// observation in the second pass, which can make a different decision.
  /// Results follow original source order, across both passes.
  static List<RecipeAmountResolution> explainStepConversion(
    String description, {
    required RecipeStepKind kind,
    required double coffeeAmount,
    required double waterAmount,
  }) {
    final trace = <RecipeAmountResolution>[];
    _convertNumericValuesToExpressionsDetailed(
      description: description,
      kind: kind,
      coffeeAmount: coffeeAmount,
      waterAmount: waterAmount,
      trace: trace,
    );
    return List.unmodifiable(trace);
  }

  static String renderDescription(
    String description, {
    required double coffeeAmount,
    required double waterAmount,
    bool compact = false,
  }) {
    final withExpressions = description.replaceAllMapped(_expressionRegex, (
      match,
    ) {
      final multiplier = double.tryParse(match.group(1) ?? '');
      final variable = (match.group(2) ?? '').toLowerCase();
      final unit = match.group(3) ?? '';
      if (multiplier == null) return match.group(0)!;

      final base =
          variable == finalCoffeeAmount ||
              variable == RecipeExpressionService.coffeeAmount
          ? coffeeAmount
          : waterAmount;
      return '${_formatAmount(multiplier * base, compact: compact)}$unit';
    });

    return withExpressions
        .replaceAll(
          '<${RecipeExpressionService.coffeeAmount}>',
          _formatAmount(coffeeAmount, compact: compact),
        )
        .replaceAll(
          '<${RecipeExpressionService.waterAmount}>',
          _formatAmount(waterAmount, compact: compact),
        )
        .replaceAll(
          '<$finalCoffeeAmount>',
          _formatAmount(coffeeAmount, compact: compact),
        )
        .replaceAll(
          '<$finalWaterAmount>',
          _formatAmount(waterAmount, compact: compact),
        );
  }

  static RecipeExpressionProcessingResult processStepsForSavingDetailed(
    List<BrewStepModel> steps,
    double coffeeAmount,
    double waterAmount,
  ) {
    final stepResults = <RecipeExpressionStepResult>[];
    final processedSteps = <BrewStepModel>[];

    for (var index = 0; index < steps.length; index++) {
      final step = steps[index];
      final kind = index == 0
          ? RecipeStepKind.preparation
          : RecipeStepKind.brew;
      final conversion = _convertNumericValuesToExpressionsDetailed(
        description: step.description,
        kind: kind,
        coffeeAmount: coffeeAmount,
        waterAmount: waterAmount,
      );
      final issues = [
        ...conversion.issues,
        ...validateTemplate(conversion.description),
      ];
      final processedDescription = conversion.description;
      final processedStep = step.copyWith(description: processedDescription);
      processedSteps.add(processedStep);
      stepResults.add(
        RecipeExpressionStepResult(
          originalStep: step,
          step: processedStep,
          previewDescription: renderDescription(
            processedDescription,
            coffeeAmount: coffeeAmount,
            waterAmount: waterAmount,
            compact: true,
          ),
          issues: issues,
        ),
      );
    }

    return RecipeExpressionProcessingResult(
      steps: processedSteps,
      stepResults: stepResults,
    );
  }

  static List<BrewStepModel> processStepsForSaving(
    List<BrewStepModel> steps,
    double coffeeAmount,
    double waterAmount, [
    Object? _,
  ]) {
    return processStepsForSavingDetailed(
      steps,
      coffeeAmount,
      waterAmount,
    ).steps;
  }

  static List<RecipeExpressionIssue> validateTemplate(String template) {
    final issues = <RecipeExpressionIssue>[];
    final unsupportedPlaceholders = <String>[];

    for (final match in _placeholderRegex.allMatches(template)) {
      final placeholder = '<${match.group(1)}>';
      if (!_isKnownPlaceholder(placeholder)) {
        unsupportedPlaceholders.add(placeholder);
      }
    }

    if (unsupportedPlaceholders.isNotEmpty) {
      issues.add(
        RecipeExpressionIssue(
          code: 'unsupported_placeholder',
          message:
              'Unsupported placeholders: ${unsupportedPlaceholders.join(', ')}',
        ),
      );
    }

    final strippedValidExpressions = template.replaceAll(
      _canonicalExpressionRegex,
      '',
    );
    if (_knownPlaceholderRegex.hasMatch(strippedValidExpressions)) {
      issues.add(
        const RecipeExpressionIssue(
          code: 'invalid_scalable_expression',
          message:
              'Coffee and water placeholders must be inside a multiplier expression.',
        ),
      );
    }

    if (!_hasBalancedParentheses(template)) {
      issues.add(
        const RecipeExpressionIssue(
          code: 'unbalanced_parentheses',
          message: 'Step description contains unbalanced parentheses.',
        ),
      );
    }

    if (_danglingMultiplierRegex.hasMatch(strippedValidExpressions)) {
      issues.add(
        const RecipeExpressionIssue(
          code: 'invalid_scalable_expression',
          message: 'Step description contains incomplete multiplier syntax.',
        ),
      );
    }

    return issues;
  }

  static _ConversionResult _convertNumericValuesToExpressionsDetailed({
    required String description,
    required RecipeStepKind kind,
    required double coffeeAmount,
    required double waterAmount,
    List<RecipeAmountResolution>? trace,
  }) {
    if (description.trim().isEmpty) {
      return _ConversionResult(description: description, issues: const []);
    }

    final issues = <RecipeExpressionIssue>[];
    // Map intermediate offsets back into the original description.
    var rangeLengthDelta = 0;
    final rangeReplacements = <({int end, int delta})>[];

    int originalOffset(int offset) =>
        offset -
        rangeReplacements
            .where((replacement) => replacement.end <= offset)
            .fold<int>(0, (sum, replacement) => sum + replacement.delta);

    final withRanges = description.replaceAllMapped(_amountRangeRegex, (match) {
      final start = match.start;
      final lower = _parseLocalizedNumber(match.group(1)!);
      final upper = _parseLocalizedNumber(match.group(2)!);
      final unit = match.group(3)!;
      String finish(
        String output,
        RecipeAmountResolutionReason reason, [
        String? placeholder,
      ]) {
        trace?.add(
          RecipeAmountResolution(
            start: start,
            end: match.end,
            originalStart: start,
            originalEnd: match.end,
            value: upper!,
            unit: unit,
            isRange: true,
            placeholder: placeholder,
            reason: reason,
            offsetsInRangeSubstitutedText: false,
          ),
        );
        final delta = output.length - (match.end - start);
        rangeReplacements.add((
          end: match.end + rangeLengthDelta + delta,
          delta: delta,
        ));
        rangeLengthDelta += delta;
        return output;
      }

      if (lower == null || upper == null || lower < 0.1 || upper < 0.1) {
        if (upper == null) return match.group(0)!;
        return finish(
          match.group(0)!,
          RecipeAmountResolutionReason.skippedBelowMinimum,
        );
      }
      final skipReason = _amountSkipReason(description, start, match.end);
      if (skipReason != null) {
        return finish(match.group(0)!, skipReason);
      }

      final resolved = _resolvePlaceholder(
        description: description,
        kind: kind,
        matchStart: start,
        matchEnd: match.end,
        amountText: match.group(0)!,
        value: upper,
        coffeeAmount: coffeeAmount,
        waterAmount: waterAmount,
      );
      if (resolved.issue != null) issues.add(resolved.issue!);
      final placeholder = resolved.placeholder;
      if (placeholder == null) return finish(match.group(0)!, resolved.reason);
      final baseAmount = placeholder == finalCoffeeAmount
          ? coffeeAmount
          : waterAmount;
      if (baseAmount <= 0) {
        return finish(
          match.group(0)!,
          RecipeAmountResolutionReason.skippedNoBaseAmount,
        );
      }

      return finish(
        '(${formatMultiplier(lower / baseAmount)} x <$placeholder>)-'
        '(${formatMultiplier(upper / baseAmount)} x <$placeholder>)'
        '${unit.trim()}',
        resolved.reason,
        placeholder,
      );
    });

    final converted = withRanges.replaceAllMapped(_amountRegex, (match) {
      final start = match.start;
      final value = _parseLocalizedNumber(match.group(1)!);
      final unit = match.group(2)!;
      String finish(
        String output,
        RecipeAmountResolutionReason reason, [
        String? placeholder,
      ]) {
        trace?.add(
          RecipeAmountResolution(
            start: start,
            end: match.end,
            originalStart: originalOffset(start),
            originalEnd: originalOffset(match.end),
            value: value!,
            unit: unit,
            isRange: false,
            placeholder: placeholder,
            reason: reason,
            offsetsInRangeSubstitutedText: withRanges != description,
          ),
        );
        return output;
      }

      if (value == null) return match.group(0)!;
      if (value < 0.1) {
        return finish(
          match.group(0)!,
          RecipeAmountResolutionReason.skippedBelowMinimum,
        );
      }
      final skipReason = _amountSkipReason(withRanges, start, match.end);
      if (skipReason != null) {
        return finish(match.group(0)!, skipReason);
      }

      final resolved = _resolvePlaceholder(
        description: withRanges,
        kind: kind,
        matchStart: start,
        matchEnd: match.end,
        amountText: match.group(0)!,
        value: value,
        coffeeAmount: coffeeAmount,
        waterAmount: waterAmount,
      );
      if (resolved.issue != null) issues.add(resolved.issue!);
      final placeholder = resolved.placeholder;
      if (placeholder == null) return finish(match.group(0)!, resolved.reason);
      final baseAmount = placeholder == finalCoffeeAmount
          ? coffeeAmount
          : waterAmount;
      if (baseAmount <= 0) {
        return finish(
          match.group(0)!,
          RecipeAmountResolutionReason.skippedNoBaseAmount,
        );
      }

      return finish(
        '(${formatMultiplier(value / baseAmount)} x <$placeholder>)'
        '${unit.trim()}',
        resolved.reason,
        placeholder,
      );
    });

    // Preserve source order even though the converter scans ranges first.
    trace?.sort((a, b) => a.originalStart.compareTo(b.originalStart));
    return _ConversionResult(description: converted, issues: issues);
  }

  static _ResolvedPlaceholder _resolvePlaceholder({
    required String description,
    required RecipeStepKind kind,
    required int matchStart,
    required int matchEnd,
    required String amountText,
    required double value,
    required double coffeeAmount,
    required double waterAmount,
  }) {
    // A whole dose or whole water amount is that total, as in the backend's
    // resolveAmountPlaceholder (Defect 1). The dose rule is limited to the
    // preparation step: in a brew step, an amount that equals the dose is more
    // likely water (on the 399 labels this kept all 34 gains and the one
    // brew-step regression went away).
    final isCoffeeTotal = (value - coffeeAmount).abs() < 0.01;
    final isWaterTotal = (value - waterAmount).abs() < 0.01;
    if (isCoffeeTotal && !isWaterTotal && kind == RecipeStepKind.preparation) {
      return const _ResolvedPlaceholder(
        placeholder: finalCoffeeAmount,
        reason: RecipeAmountResolutionReason.exactTotalCoffee,
      );
    }
    if (isWaterTotal && !isCoffeeTotal) {
      return const _ResolvedPlaceholder(
        placeholder: finalWaterAmount,
        reason: RecipeAmountResolutionReason.exactTotalWater,
      );
    }

    final contextStart = matchStart - 32 < 0 ? 0 : matchStart - 32;
    final contextEnd = matchEnd + 32 > description.length
        ? description.length
        : matchEnd + 32;
    // Mask whole tokens before clipping so partial placeholders cannot leak
    // keywords into context. Spaces preserve all UTF-16 match offsets.
    final keywordDescription = description.replaceAllMapped(
      _placeholderRegex,
      (match) => ' ' * (match.end - match.start),
    );
    final context = keywordDescription
        .substring(contextStart, contextEnd)
        .toLowerCase();

    final coffeeDistance = _nearestKeywordDistance(
      context,
      contextStart,
      matchStart,
      matchEnd,
      _coffeeContextKeywords,
    );
    final waterDistance = _nearestKeywordDistance(
      context,
      contextStart,
      matchStart,
      matchEnd,
      _waterContextKeywords,
    );

    // Both coffee keyword paths share the preparation-only bound. Exact
    // totals returned above are deliberately never overturned.
    if (coffeeDistance != null &&
        (waterDistance == null || coffeeDistance < waterDistance)) {
      if (kind == RecipeStepKind.preparation &&
          coffeeAmount > 0 &&
          waterAmount > 0 &&
          value > coffeeAmount * coffeeDoseBoundFactor) {
        return const _ResolvedPlaceholder(
          placeholder: finalWaterAmount,
          reason: RecipeAmountResolutionReason.coffeeBoundWater,
        );
      }
      return const _ResolvedPlaceholder(
        placeholder: finalCoffeeAmount,
        reason: RecipeAmountResolutionReason.coffeeKeyword,
      );
    }
    if (waterDistance != null && coffeeDistance == null) {
      return const _ResolvedPlaceholder(
        placeholder: finalWaterAmount,
        reason: RecipeAmountResolutionReason.waterKeyword,
      );
    }
    if (coffeeDistance != null && waterDistance != null) {
      if (waterDistance < coffeeDistance) {
        return const _ResolvedPlaceholder(
          placeholder: finalWaterAmount,
          reason: RecipeAmountResolutionReason.waterKeyword,
        );
      }
      // Coffee and water wording are exactly equidistant — leave the amount
      // unconverted and let the user decide.
      return _ResolvedPlaceholder(
        reason: RecipeAmountResolutionReason.keywordTie,
        issue: RecipeExpressionIssue(
          code: 'ambiguous_amount',
          message:
              'A step amount is equally close to coffee and water wording. Clarify whether it belongs to coffee or water.',
          amount: amountText,
        ),
      );
    }
    if (kind == RecipeStepKind.brew) {
      return const _ResolvedPlaceholder(
        placeholder: finalWaterAmount,
        reason: RecipeAmountResolutionReason.brewDefaultWater,
      );
    }

    if (coffeeAmount > 0 && waterAmount > 0) {
      final isDose = value <= coffeeAmount * coffeeDoseBoundFactor;
      return _ResolvedPlaceholder(
        placeholder: isDose ? finalCoffeeAmount : finalWaterAmount,
        reason: isDose
            ? RecipeAmountResolutionReason.preparationDoseCoffee
            : RecipeAmountResolutionReason.preparationDoseWater,
      );
    }

    final multiplier = getCleanestMultiplier(value, coffeeAmount, waterAmount);
    final coffeeScore = calculateCleanScore(value / coffeeAmount);
    final waterScore = calculateCleanScore(value / waterAmount);
    final isAmbiguous = (coffeeScore - waterScore).abs() < 5;
    if (isAmbiguous) {
      return _ResolvedPlaceholder(
        reason: RecipeAmountResolutionReason.preparationAmbiguous,
        issue: RecipeExpressionIssue(
          code: 'ambiguous_amount',
          message:
              'A step amount could not be confidently assigned to coffee or water.',
          amount: amountText,
        ),
      );
    }
    return _ResolvedPlaceholder(
      reason: multiplier['type'] == 'coffee'
          ? RecipeAmountResolutionReason.preparationCleanScoreCoffee
          : RecipeAmountResolutionReason.preparationCleanScoreWater,
      placeholder: multiplier['type'] == 'coffee'
          ? finalCoffeeAmount
          : finalWaterAmount,
    );
  }

  /// Smallest gap in characters between the amount match and any keyword
  /// occurrence inside the context window, or null when no keyword is found.
  static int? _nearestKeywordDistance(
    String lowerContext,
    int contextStart,
    int matchStart,
    int matchEnd,
    Set<String> keywords,
  ) {
    int? best;
    for (final keyword in keywords) {
      final needsWordBoundary = _wordBoundaryKeywordRegex.hasMatch(keyword);
      var searchFrom = 0;
      while (true) {
        final index = lowerContext.indexOf(keyword, searchFrom);
        if (index < 0) break;
        searchFrom = index + 1;
        final end = index + keyword.length;
        if (needsWordBoundary) {
          // Use runes to keep supplementary Unicode letters/digits intact.
          final before = lowerContext.substring(0, index).runes;
          final after = lowerContext.substring(end).runes;
          if ((before.isNotEmpty &&
                  _wordCharacterRegex.hasMatch(
                    String.fromCharCode(before.last),
                  )) ||
              (keyword.runes.length <= 3 &&
                  after.isNotEmpty &&
                  _wordCharacterRegex.hasMatch(
                    String.fromCharCode(after.first),
                  ))) {
            continue;
          }
        }
        final keywordStart = contextStart + index;
        final keywordEnd = keywordStart + keyword.length;
        final distance = keywordEnd <= matchStart
            ? matchStart - keywordEnd
            : (keywordStart >= matchEnd ? keywordStart - matchEnd : 0);
        if (best == null || distance < best) best = distance;
      }
    }
    return best;
  }

  static RecipeAmountResolutionReason? _amountSkipReason(
    String text,
    int start,
    int end,
  ) {
    if (_isInsideExpression(text, start)) {
      return RecipeAmountResolutionReason.skippedInsideExpression;
    }
    if (_isInsidePlaceholder(text, start)) {
      return RecipeAmountResolutionReason.skippedInsidePlaceholder;
    }

    final tail = text.substring(
      end,
      end + 16 > text.length ? text.length : end + 16,
    );
    if (_rateContextRegex.hasMatch(tail)) {
      return RecipeAmountResolutionReason.skippedRateContext;
    }

    return null;
  }

  static bool _isInsideExpression(String text, int index) {
    final prefix = text.substring(0, index);
    final lastOpen = prefix.lastIndexOf('(');
    final lastClose = prefix.lastIndexOf(')');
    if (lastOpen <= lastClose) return false;
    final current = prefix.substring(lastOpen + 1);
    return RegExp(
      r'(?:^|\s)[\d.]+\s*(?:x|×)\s*$',
      caseSensitive: false,
    ).hasMatch(current);
  }

  static bool _isInsidePlaceholder(String text, int index) {
    final prefix = text.substring(0, index);
    final lastOpen = prefix.lastIndexOf('<');
    final lastClose = prefix.lastIndexOf('>');
    return lastOpen > lastClose;
  }

  static bool _isKnownPlaceholder(String placeholder) {
    final normalized = placeholder.toLowerCase();
    return normalized == '<$finalCoffeeAmount>' ||
        normalized == '<$finalWaterAmount>' ||
        normalized == '<$coffeeAmount>' ||
        normalized == '<$waterAmount>';
  }

  static bool _hasBalancedParentheses(String template) {
    var depth = 0;
    for (final codeUnit in template.codeUnits) {
      final char = String.fromCharCode(codeUnit);
      if (char == '(') {
        depth += 1;
      } else if (char == ')') {
        depth -= 1;
        if (depth < 0) return false;
      }
    }
    return depth == 0;
  }

  static double? _parseLocalizedNumber(String value) {
    final normalized = value
        .replaceAllMapped(RegExp(r'[٠-٩]'), (match) {
          return '${match.group(0)!.codeUnitAt(0) - 0x0660}';
        })
        .replaceAllMapped(RegExp(r'[۰-۹]'), (match) {
          return '${match.group(0)!.codeUnitAt(0) - 0x06F0}';
        })
        .replaceAll(',', '.');
    return double.tryParse(normalized);
  }

  static String _formatAmount(double value, {required bool compact}) {
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 0.05) return rounded.round().toString();
    final digits = compact ? 1 : 2;
    return value.toStringAsFixed(digits).replaceAll(RegExp(r'\.?0+$'), '');
  }
}
