#if FoundationInterop
#if canImport(FoundationEssentials)
public import FoundationEssentials
#else
public import Foundation
#endif

@available(anyAppleOS 26.0, *)
extension Decimal128 {
  @usableFromInline
  internal init(
    _ source: Decimal,
    _rounding rule: _DecimalFloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    guard !source.isNaN else {
      self = .nan
      return
    }
    guard !source.isZero else {
      self = .zero
      return
    }
    var e = source.exponent + 6176
    var c = UInt128(source.significand.description)!
    Self._select(
      biasedExponent: &e,
      nonzeroSignificand: &c,
      boundedPreferredBiasedExponent: 127 + 6176)
    self = ._pack(
      isSignMinus: source.sign == .minus,
      biasedExponent: e,
      significand: (0, c),
      rule,
      &flags)
  }

  /// Creates a decimal floating-point value from the compacted representation
  /// of a Foundation decimal.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameter source: The Foundation decimal value to convert.
  @inline(always)
  public init(compacting source: Decimal) {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
    self.init(source, _rounding: .toNearestOrEven, &flags)
  }

  /// Creates a decimal floating-point value from the compacted representation
  /// of a Foundation decimal, accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - source: The Foundation decimal value to convert.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public init(
    compacting source: Decimal,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self.init(source, _rounding: .toNearestOrEven, &flags)
  }

  /// Creates a decimal floating-point value from the compacted representation
  /// of a Foundation decimal.
  ///
  /// The result is rounded if needed using `rule`.
  ///
  /// - Parameters:
  ///   - source: The Foundation decimal value to convert.
  ///   - rule: The rounding rule to use for an inexact result.
  @inline(always)
  public init(
    compacting source: Decimal,
    rounding rule: FloatingPointRoundingRule
  ) {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
    self.init(source, _rounding: .init(rule), &flags)
  }

  /// Creates a decimal floating-point value from the compacted representation
  /// of a Foundation decimal, accumulating status flags.
  ///
  /// The result is rounded if needed using `rule`.
  ///
  /// - Parameters:
  ///   - source: The Foundation decimal value to convert.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public init(
    compacting source: Decimal,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self.init(source, _rounding: .init(rule), &flags)
  }

  /// Creates a decimal floating-point value from the compacted representation
  /// of a Foundation decimal, if it can be represented exactly.
  ///
  /// If `source` is NaN or can't be represented exactly after conversion,
  /// the result is `nil`.
  ///
  /// - Parameter source: The Foundation decimal value to convert.
  @inline(always)
  public init?(exactly source: Decimal) {
    if source.isNaN { return nil }
    var flags: DecimalFloatingPointStatusFlags = []
    self.init(source, _rounding: .toNearestOrEven, &flags)
    if flags.contains(.inexact) { return nil }
  }
}

@available(anyAppleOS 26.0, *)
extension Decimal {
  @usableFromInline
  internal static func _convert(
    _ source: Decimal128,
    rounding rule: _DecimalFloatingPointRoundingRule
  ) -> (result: Decimal, inexact: Bool) {
    guard source._isFiniteNonzero else {
      return (source.isFinite ? .zero : .nan, false)
    }
    let q = Int(source.exponentBitPattern) - 6176
    if q > 127 {
      // The largest Foundation decimal is `UInt128.max * 10**127`.
      guard q <= 165 else { return (.nan, true) }
      // Older parsers reject "1e128" but accept "10e127".
      let sign = source._isSignMinus ? "-" : ""
      let zeros = String(repeating: "0", count: q - 127)
      let digits = "\(sign)\(source.significandBitPattern)\(zeros)e127"
      guard let result = Self(string: digits) else { return (.nan, true) }
      return (result, false)
    }
    var source = source
    var inexact = false
    if q < -128 {
      // Older parsers reject "1.0e-128" but accept "1e-128".
      let unit = Decimal128(
        sign: .plus, exponentBitPattern: 6176 - 128, significandBitPattern: 1)
      var flags: DecimalFloatingPointStatusFlags = []
      source = source._quantized(by: unit, rounding: rule, &flags)
      inexact = flags.contains(.inexact)
      if source.isZero { return (.zero, inexact) }
    }
    return (Self(string: source.description)!, inexact)
  }

  /// Creates a Foundation decimal from a decimal floating-point value.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  /// If `source` is infinite or has a finite magnitude that overflows after
  /// conversion, the result is NaN.
  ///
  /// - Parameter source: The decimal floating-point value to convert.
  @inline(always)
  public init(_ source: Decimal128) {
    self = Self._convert(source, rounding: .toNearestOrEven).result
  }

  /// Creates a Foundation decimal from a decimal floating-point value,
  /// if it can be represented exactly.
  ///
  /// If `source` is not finite or can't be represented exactly after
  /// conversion, the result is `nil`. `+0` and `-0` both convert to zero.
  ///
  /// - Parameter source: The decimal floating-point value to convert.
  @inline(always)
  public init?(exactly source: Decimal128) {
    guard source.isFinite else { return nil }
    let (result, inexact) = Self._convert(source, rounding: .toNearestOrEven)
    guard !inexact else { return nil }
    self = result
  }
}
#endif
