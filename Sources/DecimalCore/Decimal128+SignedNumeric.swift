@available(anyAppleOS 26.0, *)
extension Decimal128: SignedNumeric {
  @inline(always)
  public mutating func negate() {
    bitPattern ^= 1 &<< 127
  }

  @inline(always)
  public static prefix func - (operand: Decimal128) -> Decimal128 {
    var result = operand
    result.negate()
    return result
  }
}

@usableFromInline
@objc
internal enum _DecimalFloatingPointRoundingRule: UInt8 {
  case toNearestOrEven = 0
  case toNearestOrAwayFromZero = 1
  case towardZero = 2
  case awayFromZero = 3
  case down = 4
  case up = 5

  @inlinable
  @inline(always)
  internal init(_ rule: FloatingPointRoundingRule) {
    self =
      switch rule {
      case .toNearestOrEven: .toNearestOrEven
      case .toNearestOrAwayFromZero: .toNearestOrAwayFromZero
      case .towardZero: .towardZero
      case .awayFromZero: .awayFromZero
      case .down: .down
      case .up: .up
      @unknown default: fatalError("Unknown rounding rule.")
      }
  }
}

@available(anyAppleOS 26.0, *)
extension Decimal128 {
  @inlinable
  @inline(always)
  internal static func _roundsAway(
    isSignMinus: Bool,
    significand: UInt128,
    digit: UInt8,
    sticky: Bool,
    _ rule: _DecimalFloatingPointRoundingRule
  ) -> Bool {
    assert(digit < 10)
    guard digit != 0 || sticky else { return false }
    switch rule {
    case .toNearestOrEven:
      return digit > 5 || (digit == 5 && (sticky || (significand & 1) != 0))
    case .toNearestOrAwayFromZero:
      return digit >= 5
    case .towardZero:
      return false
    case .awayFromZero:
      return true
    case .down:
      return isSignMinus
    case .up:
      return !isSignMinus
    @unknown default:
      fatalError("Unknown rounding rule.")
    }
  }

  /// Select the cohort member with exponent closest to the preferred exponent
  /// without changing the represented value.
  @inlinable
  @inline(always)
  internal static func _select(
    biasedExponent e: inout Int,
    nonzeroSignificand quo: inout UInt128,
    boundedPreferredBiasedExponent pe: Int
  ) {
    if e < pe {
      if (quo & 1) == 0, let quo_ = quo._quotientIfExactDividingBy10() {
        var delta = pe &- (e &+ 1)
        quo = quo_
        if delta >= 32 && (quo & 0xFFFFFFFF) == 0,
            let quo_ = quo._quotientIfExactDividingBy1e32() {
          delta &-= 32
          quo = quo_
        }
        if delta >= 16 && (quo & 0xFFFF) == 0,
            let quo_ = quo._quotientIfExactDividingBy1e16() {
          delta &-= 16
          quo = quo_
        }
        if delta >= 8 && (quo & 0xFF) == 0,
            let quo_ = quo._quotientIfExactDividingBy1e8() {
          delta &-= 8
          quo = quo_
        }
        if delta >= 4 && (quo & 0xF) == 0,
            let quo_ = quo._quotientIfExactDividingBy10000() {
          delta &-= 4
          quo = quo_
        }
        if delta >= 2 && (quo & 0x3) == 0,
            let quo_ = quo._quotientIfExactDividingBy100() {
          delta &-= 2
          quo = quo_
        }
        if delta >= 1 && (quo & 1) == 0,
            let quo_ = quo._quotientIfExactDividingBy10() {
          delta &-= 1
          quo = quo_
        }
        e = pe &- delta
      }
    } else if e > pe {
      let n = min(e &- pe, max(0, 33 &- quo._commonLogarithm))
      quo &*= unsafe ._exp10(unchecked: n)
      e &-= n
    }
  }

  @inlinable
  @inline(always)
  internal static func _overflow(
    isSignMinus: Bool,
    _ rule: _DecimalFloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    let infinite: Bool =
      switch rule {
      case .toNearestOrEven: true
      case .toNearestOrAwayFromZero: true
      case .towardZero: false
      case .awayFromZero: true
      case .down: isSignMinus
      case .up: !isSignMinus
      @unknown default: fatalError("Unknown rounding rule.")
      }
    let magnitude: Self = infinite ? .infinity : .greatestFiniteMagnitude
    _raise(.overflowInexact, in: &flags)
    return isSignMinus ? -magnitude : magnitude
  }

  // Returns the number of decimal digits in the given integer significand
  // minus the precision of this format.
  @inline(always)
  internal static func _excessPrecision(
    _ significand: (high: UInt128, low: UInt128)
  ) -> Int {
    assert(
      significand > (0, 0) &&
      significand < (0x25179157C93EC73E23FA32AA4F, 0x9d3bda934d8ee6a00000000000000000) /* 1e69 */)
    let (hi, lo) = significand
    if hi == 0 { return lo._commonLogarithm &- 33 }
    // See explanatory comment in `UInt128._commonLogarithm`.
    let n = ((1233 &* (255 &- hi.leadingZeroBitCount)) &>> 12) &- 33
    // Since `_exp10_shr128[0]` gives the high half of `10**39`,
    // to compare the given integer significand against `10**(n + 34)`
    // we'll look up index `n + 34 - 39`.
    let cutoff = unsafe UInt128._exp10_shr128[unchecked: n &- 5]
    if hi != cutoff { return hi > cutoff ? n &+ 1 : n }
    let divisor = unsafe UInt128._exp10[unchecked: n]
    return lo >= divisor &* ._1e34 ? n &+ 1 : n
  }

  /// Returns the given intermediate result packed into a `Decimal128`,
  /// handling exponent limits and rounding according to the given rule.
  ///
  /// For exact results, the cohort member is selected with biased exponent
  /// closest to `preferredBiasedExponent ?? biasedExponent` (after clamping to
  /// the encodable exponent range).
  ///
  /// - Precondition: `significand` is less than `1e69`; if `sticky` is `true`,
  ///   `significand` is at least `1e34`.
  @usableFromInline
  internal static func _pack(
      isSignMinus: Bool,
      biasedExponent: Int,
      significand: (high: UInt128, low: UInt128),
      sticky: Bool = false,
      preferredBiasedExponent: Int? = nil,
      _ rule: _DecimalFloatingPointRoundingRule,
      _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    var e = biasedExponent
    let (hi, lo) = significand
    assert(!sticky || (hi, lo) >= (0, ._1e34))
    assert((hi, lo) < UInt128._1e34.multipliedFullWidth(by: ._exp10[35]))
    if (hi, lo) == (0, 0) {
      let pe = min(12287, max(0, preferredBiasedExponent ?? biasedExponent))
      let abs = Self(bitPattern: UInt128(truncatingIfNeeded: pe) &<< 113)
      return isSignMinus ? -abs : abs
    }
    if e > 12320 {
      return _overflow(isSignMinus: isSignMinus, rule, &flags)
    }
    if e < -69 {
      let nextAway = _roundsAway(
        isSignMinus: isSignMinus,
        significand: 0,
        digit: 0,
        sticky: true,
        rule)
      let abs = Self(bitPattern: nextAway ? 1 : 0)
      _raise(.underflowInexact, in: &flags)
      return isSignMinus ? -abs : abs
    }

    // Per IEEE 754, detect tininess before rounding.
    let isTinyAndMaybeInexact: Bool = if e >= 0 {
      false // Exact even if tiny.
    } else if e < -35 {
      true
    } else if e < -5 {
      unsafe hi == 0 || (hi, lo) <
        UInt128._exp10[unchecked: -e]._multipliedFullWidth(by: ._1e33)
    } else {
      unsafe hi == 0 && lo < ._exp10[unchecked: 33 &- e]
    }

    // Remove decimal digits from intermediate result, if necessary.
    var divisor, quo, rem: UInt128
    var sticky = sticky
    if isTinyAndMaybeInexact {
      if e < -38 {
        let (q, r) =
          UInt128._quotientAndRemainder(fullWidth: (hi, lo), dividingBy1e: 38)
        if r != 0 { sticky = true }
        let n = -e &- 38
        divisor = ._exp10[n]
        (quo, rem) = q._quotientAndRemainder(dividingBy1e: n)
        e = 0
      } else {
        let n = -e
        divisor = unsafe ._exp10[unchecked: n]
        (quo, rem) =
          UInt128._quotientAndRemainder(fullWidth: (hi, lo), dividingBy1e: n)
        e = 0
      }
    } else if hi != 0 || lo >= ._1e34 {
      let n = _excessPrecision(significand)
      divisor = unsafe ._exp10[unchecked: n]
      if hi == 0 {
        (quo, rem) = lo._quotientAndRemainder(dividingBy1e: n)
      } else {
        // Divide by `10**n` using a scaled reciprocal.
        let (multiplier, shift) = unsafe UInt128._divisionBy1e[unchecked: n]
        // Since the quotient has 34 digits, shifting the dividend right
        // by `floor(log2(10**n))` leaves at most 114 bits, so we can keep
        // as many as 14 guard bits in `a`.
        let s = shift &+ n &- 14
        let a = (hi &<< (128 &- s)) | (lo &>> s)
        // Round the reciprocal down also,
        // so that `quo` is the exact integer quotient
        // or underestimates it by one.
        let b = multiplier &- 1
        quo = a._multipliedFullWidth(by: b).high &>> 14
        rem = lo &- quo &* divisor
        if rem >= divisor {
          quo &+= 1
          rem &-= divisor
        }
      }
      e &+= n
    } else {
      divisor = 1
      (quo, rem) = (lo, 0)
    }

    let inexact = rem != 0 || sticky
    if !inexact {
      // Select exact cohort before checking for overflow.
      let pe = min(12287, max(0, preferredBiasedExponent ?? biasedExponent))
      _select(
        biasedExponent: &e,
        nonzeroSignificand: &quo,
        boundedPreferredBiasedExponent: pe)
    }
    guard e <= 12287 else {
      return _overflow(isSignMinus: isSignMinus, rule, &flags)
    }
    if !inexact {
      // Exact result.
      let abs = Self(bitPattern: UInt128(truncatingIfNeeded: e) &<< 113 | quo)
      return isSignMinus ? -abs : abs
    }

    // Inexact.
    let half = divisor &>> 1
    switch rule {
    case .toNearestOrEven:
      quo &+= rem &+ (sticky || (quo & 1) != 0 ? 1 : 0) > half ? 1 : 0
    case .toNearestOrAwayFromZero:
      quo &+= rem >= half ? 1 : 0
    case .towardZero:
      break
    case .awayFromZero:
      quo &+= 1
    case .down:
      quo &+= isSignMinus ? 1 : 0
    case .up:
      quo &+= isSignMinus ? 0 : 1
    @unknown default:
      fatalError("Unknown rounding rule.")
    }
    if quo == ._1e34 {
      if e == 12287 {
        _raise(.overflowInexact, in: &flags)
        return isSignMinus ? -.infinity : .infinity
      }
      quo = ._1e33
      e &+= 1
    }
    if isTinyAndMaybeInexact {
      _raise(.underflowInexact, in: &flags)
    } else {
      _raise(.inexact, in: &flags)
    }
    let abs = Self(bitPattern: UInt128(truncatingIfNeeded: e) &<< 113 | quo)
    return isSignMinus ? -abs : abs
  }
}

@available(anyAppleOS 26.0, *)
extension Decimal128: AdditiveArithmetic {
  @usableFromInline
  internal func _adding(
    _ rhs: Decimal128,
    rounding rule: _DecimalFloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    // A fast path for certain 'everyday' values. Purely an optimization.
    let lhs = self
    // See `exponentBitPattern`:
    let le = Int(truncatingIfNeeded: lhs.bitPattern &>> 113) & 0x3fff
    let re = Int(truncatingIfNeeded: rhs.bitPattern &>> 113) & 0x3fff
    let delta = le &- re
    // See `significandBitPattern`:
    if (lhs.bitPattern | rhs.bitPattern) & ((1 &<< 113) &- 1) <= 0xffff_ffff
      && max(le, re) <= 0x2fff // Neither combination field starts `0b11...`.
      && delta.magnitude <= 9
    {
      let x = Int64(UInt32(truncatingIfNeeded: lhs.bitPattern))
      let y = Int64(UInt32(truncatingIfNeeded: rhs.bitPattern))
      let x_ = lhs._isSignMinus ? 0 &- x : x
      let y_ = rhs._isSignMinus ? 0 &- y : y
      let (hi, lo) = delta < 0 ? (y_, x_) : (x_, y_)
      let scale = unsafe Int64(
        truncatingIfNeeded: UInt128._exp10[unchecked: abs(delta)])
      let sum = hi &* scale &+ lo
      if sum != 0 {
        return Self(
          sign: sum < 0 ? .minus : .plus,
          exponentBitPattern: UInt(min(le, re)),
          significandBitPattern: UInt128(sum.magnitude))
      }
      let isSignMinus = lhs._isSignMinus == rhs._isSignMinus
        ? lhs._isSignMinus
        : rule == .down
      let abs = Self(bitPattern: UInt128(min(le, re)) &<< 113)
      return isSignMinus ? -abs : abs
    }

    return _addingSlowPath(rhs, rounding: rule, &flags)
  }

  @inline(never)
  internal func _addingSlowPath(
    _ rhs: Decimal128,
    rounding rule: _DecimalFloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    var lhs = self, rhs = rhs

    // See `exponentBitPattern`:
    let le = UInt(truncatingIfNeeded: lhs.bitPattern &>> 113) & 0x3fff
    let re = UInt(truncatingIfNeeded: rhs.bitPattern &>> 113) & 0x3fff
    // See `significandBitPattern`:
    let lc = lhs.bitPattern & (1 &<< 113 &- 1)
    let rc = rhs.bitPattern & (1 &<< 113 &- 1)
    guard /* lhs._isFiniteNonzero && rhs._isFiniteNonzero */
      max(le, re) <= 0x2fff // Neither combination field starts `0b11...`.
      && lc != 0 && rc != 0 && lc < ._1e34 && rc < ._1e34
    else {
      if lhs.isSignalingNaN {
        _raise(.invalid, in: &flags)
        lhs = lhs._quiet
      }
      if rhs.isSignalingNaN {
        _raise(.invalid, in: &flags)
        rhs = rhs._quiet
      }
      if lhs.isNaN {
        return lhs._canonical
      }
      if rhs.isNaN {
        return rhs._canonical
      }

      if lhs.isInfinite {
        let isSignMinus = lhs._isSignMinus
        if rhs.isInfinite && isSignMinus != rhs._isSignMinus {
          _raise(.invalid, in: &flags)
          return .nan
        }
        return isSignMinus ? -.infinity : .infinity
      }
      if rhs.isInfinite {
        return rhs._isSignMinus ? -.infinity : .infinity
      }

      if lhs.isZero {
        if rhs.isZero {
          // Adding ±0 and ±0. See IEEE 754 §6.3.
          let isSignMinus = rule == .down
            ? lhs._isSignMinus || rhs._isSignMinus
            : lhs._isSignMinus && rhs._isSignMinus
          let e = min(lhs.exponentBitPattern, rhs.exponentBitPattern)
          let abs = Self(bitPattern: UInt128(truncatingIfNeeded: e) &<< 113)
          return isSignMinus ? -abs : abs
        }
        // Swap operands so that `lhs` is nonzero and `rhs` is zero.
        swap(&lhs, &rhs)
        // Fall through.
      }
      var e1 = lhs.exponentBitPattern
      let e2 = rhs.exponentBitPattern
      guard e1 > e2 else { return lhs }
      var c1 = lhs.significandBitPattern
      let n = min(e1 &- e2, UInt(max(0, 33 &- c1._commonLogarithm)))
      c1 &*= unsafe ._exp10[unchecked: Int(n)]
      e1 &-= n
      return Self(
        sign: lhs.sign, exponentBitPattern: e1, significandBitPattern: c1)
    }

    var (e1, e2) = (le, re)
    var (c1, c2) = (lc, rc)
    if e1 != e2 {
      if e1 < e2 {
        swap(&e1, &e2)
        swap(&c1, &c2)
        swap(&lhs, &rhs)
      }
      if c1 < ._1e33 {
        // Move toward `e2` while the integer significand has room.
        let n = Int(e1 &- e2)
        let shift = unsafe c1 < ._exp10[unchecked: max(0, 34 &- n)]
          ? n
          : 33 &- c1._commonLogarithm
        c1 &*= unsafe ._exp10[unchecked: shift]
        e1 &-= UInt(shift)
      }
    }

    if e1 == e2 {
      // A fast path for integer significands below `2**62`.
      // Purely an optimization.
      if (c1 | c2) < 1 &<< 62 {
        let x = Int64(truncatingIfNeeded: c1)
        let y = Int64(truncatingIfNeeded: c2)
        let sum =
          (lhs._isSignMinus ? 0 &- x : x) &+ (rhs._isSignMinus ? 0 &- y : y)
        let isSignMinus = rule == .down ? sum <= 0 : sum < 0 // See IEEE 754 §6.3.
        let abs = Self(bitPattern: UInt128(e1) &<< 113 | UInt128(sum.magnitude))
        return isSignMinus ? -abs : abs
      }

      // Compute the signed sum relative to the sign of `lhs`.
      let sum = c1 &+ (lhs._isSignMinus == rhs._isSignMinus ? c2 : 0 &- c2)
      c1 = Int128(bitPattern: sum).magnitude
      let isSignMinus = sum == 0
        ? rule == .down // Exact zero. See IEEE 754 §6.3.
        : (lhs.bitPattern ^ sum) & (1 &<< 127) != 0
      if c1 >= ._1e34 {
        guard e1 < 12287 else {
          return ._overflow(isSignMinus: isSignMinus, rule, &flags)
        }
        let r: UInt128
        (c1, r) = c1.quotientAndRemainder(dividingBy: 10)
        e1 &+= 1
        switch rule {
        case .toNearestOrEven:
          c1 &+= r &+ (c1 & 1) > 5 ? 1 : 0
        case .toNearestOrAwayFromZero:
          c1 &+= r >= 5 ? 1 : 0
        case .towardZero:
          break
        case .awayFromZero:
          c1 &+= r != 0 ? 1 : 0
        case .down:
          c1 &+= r != 0 && isSignMinus ? 1 : 0
        case .up:
          c1 &+= r != 0 && !isSignMinus ? 1 : 0
        @unknown default:
          fatalError("Unknown rounding rule.")
        }
        _raise(r != 0 ? .inexact : [], in: &flags)
      }
      let abs = Self(bitPattern: UInt128(truncatingIfNeeded: e1) &<< 113 | c1)
      return isSignMinus ? -abs : abs
    }

    let n = Int(e1 &- e2)
    let isSignMinus = lhs._isSignMinus

    if n <= 34 {
      // `lhs` is greater in magnitude,
      // given that `e1 > e2` and `c1` has 34 digits.
      var e = e1
      var divisor: UInt128 = unsafe ._exp10[unchecked: n]
      var (q, r) = c2.__quotientAndRemainder(dividingBy1e: n)
      var sticky = false
      if isSignMinus == rhs._isSignMinus {
        q = c1 &+ q
        if q >= ._1e34 {
          guard e < 12287 else {
            return ._overflow(isSignMinus: isSignMinus, rule, &flags)
          }
          sticky = r != 0
          (q, r) = q.quotientAndRemainder(dividingBy: 10)
          divisor = 10
          e &+= 1
        }
      } else {
        q = c1 &- q
        if r != 0 {
          q &-= 1
          r = divisor &- r
        }
        // Recover one digit if necessary.
        if q < ._1e33 {
          let digit: UInt128
          (digit, r) = r.__quotientAndRemainder(dividingBy1e: n &- 1)
          q = q &* 10 &+ digit
          divisor = unsafe ._exp10[unchecked: n &- 1]
          e &-= 1
        }
      }
      if r != 0 || sticky {
        let half = divisor &>> 1
        switch rule {
        case .toNearestOrEven:
          q &+= r &+ (sticky || (q & 1) != 0 ? 1 : 0) > half ? 1 : 0
        case .toNearestOrAwayFromZero:
          q &+= r >= half ? 1 : 0
        case .towardZero:
          break
        case .awayFromZero:
          q &+= 1
        case .down:
          q &+= isSignMinus ? 1 : 0
        case .up:
          q &+= isSignMinus ? 0 : 1
        @unknown default:
          fatalError("Unknown rounding rule.")
        }
        if q == ._1e34 {
          if e == 12287 {
            _raise(.overflowInexact, in: &flags)
            return isSignMinus ? -.infinity : .infinity
          }
          q = ._1e33
          e &+= 1
        }
        _raise(.inexact, in: &flags)
      }
      let abs = Self(bitPattern: UInt128(truncatingIfNeeded: e) &<< 113 | q)
      return isSignMinus ? -abs : abs
    }

    // Inexact.
    assert(e1 >= 35) // Never tiny.
    let sameSign = isSignMinus == rhs._isSignMinus
    let nextAwayOrToward: Bool =
      switch rule {
      case .toNearestOrEven, .toNearestOrAwayFromZero:
        c1 == ._1e33 && n == 35 && c2 > ._1e34 &>> 1 && !sameSign
      case .towardZero:
        !sameSign
      case .awayFromZero:
        sameSign
      case .down:
        rhs._isSignMinus
      case .up:
        !rhs._isSignMinus
      @unknown default:
        fatalError("Unknown rounding rule.")
      }
    if nextAwayOrToward {
      if sameSign {
        if c1 == ._1e34 &- 1 {
          if e1 == 12287 {
            _raise(.overflowInexact, in: &flags)
            return isSignMinus ? -.infinity : .infinity
          }
          c1 = ._1e33
          e1 &+= 1
        } else {
          c1 &+= 1
        }
      } else {
        if c1 == ._1e33 {
          c1 = ._1e34 &- 1
          e1 &-= 1
        } else {
          c1 &-= 1
        }
      }
    }
    let abs = Self(bitPattern: UInt128(truncatingIfNeeded: e1) &<< 113 | c1)
    _raise(.inexact, in: &flags)
    return isSignMinus ? -abs : abs
  }

  /// Adds two values and produces their sum.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// This method implements the `addition` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - lhs: The first value to add.
  ///   - rhs: The second value to add.
  /// - Returns: The sum of `lhs` and `rhs`, rounded if needed.
  @inline(always)
  public static func + (lhs: Decimal128, rhs: Decimal128) -> Decimal128 {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
    return lhs._adding(rhs, rounding: .toNearestOrEven, &flags)
  }

  /// Returns the result of adding the given value to this value,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// This method implements the `addition` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value to add to this value.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  /// - Returns: The sum of this value and `rhs`, rounded if needed.
  @inline(always)
  public func adding(
    _ rhs: Decimal128,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    _adding(rhs, rounding: .toNearestOrEven, &flags)
  }

  /// Returns the result of adding the given value to this value.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// This method implements the `addition` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value to add to this value.
  ///   - rule: The rounding rule to use for an inexact result.
  /// - Returns: The sum of this value and `rhs`, rounded if needed.
  @inline(always)
  public func adding(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule
  ) -> Decimal128 {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
    return _adding(rhs, rounding: .init(rule), &flags)
  }

  /// Returns the result of adding the given value to this value,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// This method implements the `addition` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value to add to this value.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  /// - Returns: The sum of this value and `rhs`, rounded if needed.
  @inline(always)
  public func adding(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    _adding(rhs, rounding: .init(rule), &flags)
  }

  /// Adds two values and stores the result in the left-hand-side variable.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - lhs: The first value to add.
  ///   - rhs: The second value to add.
  @inline(always)
  public static func += (lhs: inout Decimal128, rhs: Decimal128) {
    lhs = lhs + rhs
  }

  /// Adds the given value to this value in place, accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - rhs: The value to add to this value.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public mutating func add(
    _ rhs: Decimal128,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self = adding(rhs, &flags)
  }

  /// Adds the given value to this value in place.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// - Parameters:
  ///   - rhs: The value to add to this value.
  ///   - rule: The rounding rule to use for an inexact result.
  @inline(always)
  public mutating func add(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule
  ) {
    self = adding(rhs, rounding: rule)
  }

  /// Adds the given value to this value in place, accumulating status flags.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// - Parameters:
  ///   - rhs: The value to add to this value.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public mutating func add(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self = adding(rhs, rounding: rule, &flags)
  }

  /// Subtracts one value from another and produces their difference.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// This method implements the `subtraction` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - lhs: A numeric value.
  ///   - rhs: The value to subtract from `lhs`.
  /// - Returns: The result of subtracting `rhs` from `lhs`, rounded if needed.
  @inline(always)
  public static func - (lhs: Decimal128, rhs: Decimal128) -> Decimal128 {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
#if ConsensusNaN
    return lhs._adding(
      rhs.isNaN ? rhs : -rhs,
      rounding: .toNearestOrEven,
      &flags)
#else
    return lhs._adding(-rhs, rounding: .toNearestOrEven, &flags)
#endif
  }

  /// Returns the result of subtracting the given value from this value,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// This method implements the `subtraction` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value to subtract from this value.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  /// - Returns: The result of subtracting `rhs` from this value,
  ///   rounded if needed.
  @inline(always)
  public func subtracting(
    _ rhs: Decimal128,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
#if ConsensusNaN
    _adding(rhs.isNaN ? rhs : -rhs, rounding: .toNearestOrEven, &flags)
#else
    _adding(-rhs, rounding: .toNearestOrEven, &flags)
#endif
  }

  /// Returns the result of subtracting the given value from this value.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// This method implements the `subtraction` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value to subtract from this value.
  ///   - rule: The rounding rule to use for an inexact result.
  /// - Returns: The result of subtracting `rhs` from this value,
  ///   rounded if needed.
  @inline(always)
  public func subtracting(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule
  ) -> Decimal128 {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
#if ConsensusNaN
    return _adding(rhs.isNaN ? rhs : -rhs, rounding: .init(rule), &flags)
#else
    return _adding(-rhs, rounding: .init(rule), &flags)
#endif
  }

  /// Returns the result of subtracting the given value from this value,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// This method implements the `subtraction` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value to subtract from this value.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  /// - Returns: The result of subtracting `rhs` from this value,
  ///   rounded if needed.
  @inline(always)
  public func subtracting(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
#if ConsensusNaN
    _adding(rhs.isNaN ? rhs : -rhs, rounding: .init(rule), &flags)
#else
    _adding(-rhs, rounding: .init(rule), &flags)
#endif
  }

  /// Subtracts the second value from the first
  /// and stores the difference in the left-hand-side variable.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - lhs: A numeric value.
  ///   - rhs: The value to subtract from `lhs`.
  @inline(always)
  public static func -= (lhs: inout Decimal128, rhs: Decimal128) {
    lhs = lhs - rhs
  }

  /// Subtracts the given value from this value in place,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - rhs: The value to subtract from this value.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public mutating func subtract(
    _ rhs: Decimal128,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self = subtracting(rhs, &flags)
  }

  /// Subtracts the given value from this value in place.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// - Parameters:
  ///   - rhs: The value to subtract from this value.
  ///   - rule: The rounding rule to use for an inexact result.
  @inline(always)
  public mutating func subtract(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule
  ) {
    self = subtracting(rhs, rounding: rule)
  }

  /// Subtracts the given value from this value in place,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// - Parameters:
  ///   - rhs: The value to subtract from this value.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public mutating func subtract(
    _ rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self = subtracting(rhs, rounding: rule, &flags)
  }
}

@available(anyAppleOS 26.0, *)
extension Decimal128: Numeric {
  @usableFromInline
  internal func _multiplied(
    by rhs: Decimal128,
    rounding rule: _DecimalFloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    var lhs = self, rhs = rhs
    let isSignMinus = lhs._isSignMinus != rhs._isSignMinus

    // See `exponentBitPattern`:
    let le = Int(truncatingIfNeeded: lhs.bitPattern &>> 113) & 0x3fff
    let re = Int(truncatingIfNeeded: rhs.bitPattern &>> 113) & 0x3fff
    // See `significandBitPattern`:
    let lc = lhs.bitPattern & ((1 &<< 113) &- 1)
    let rc = rhs.bitPattern & ((1 &<< 113) &- 1)
    let smol = (lc | rc) <= 0xffff_ffff_ffff_ffff /* UInt64.max */
    guard /* lhs.isFinite && lhs.isCanonical && rhs.isFinite && rhs.isCanonical */
      max(le, re) <= 0x2fff // Neither combination field starts `0b11...`.
      && (smol || (lc < ._1e34 && rc < ._1e34))
    else {
      if lhs.isSignalingNaN {
        _raise(.invalid, in: &flags)
        lhs = lhs._quiet
      }
      if rhs.isSignalingNaN {
        _raise(.invalid, in: &flags)
        rhs = rhs._quiet
      }
      if lhs.isNaN {
        return lhs._canonical
      }
      if rhs.isNaN {
        return rhs._canonical
      }

      if lhs.isInfinite {
        if rhs.isZero {
          _raise(.invalid, in: &flags)
          return .nan
        }
        return isSignMinus ? -.infinity : .infinity
      }
      if rhs.isInfinite {
        if lhs.isZero {
          _raise(.invalid, in: &flags)
          return .nan
        }
        return isSignMinus ? -.infinity : .infinity
      }

      let e = Int(lhs.exponentBitPattern) &- 6176 &+ Int(rhs.exponentBitPattern)
      let abs = Self(
        bitPattern: UInt128(truncatingIfNeeded: min(12287, max(e, 0))) &<< 113)
      return isSignMinus ? -abs : abs
    }

    // Compute the intermediate result.
    // (Note that we admit canonical zero here.)
    let e = le &+ re &- 6176
    let product: (high: UInt128, low: UInt128)
    if smol {
      let x = UInt64(truncatingIfNeeded: lc)
      let y = UInt64(truncatingIfNeeded: rc)
      product = (0, UInt128(x) &* UInt128(y) /* lc &* rc */)
    } else {
      product = lc._multipliedFullWidth(by: rc)
    }
    if product.high == 0 && product.low < ._1e34 && e >= 0 && e <= 12287 {
      let abs = Self(
        bitPattern: UInt128(truncatingIfNeeded: e) &<< 113 | product.low)
      return isSignMinus ? -abs : abs
    }
    return ._pack(
      isSignMinus: isSignMinus,
      biasedExponent: e,
      significand: product,
      rule,
      &flags)
  }

  /// Multiplies two values and produces their product.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// This method implements the `multiplication` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - lhs: The first value to multiply.
  ///   - rhs: The second value to multiply.
  /// - Returns: The product of `lhs` and `rhs`, rounded if needed.
  @inline(always)
  public static func * (lhs: Decimal128, rhs: Decimal128) -> Decimal128 {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
    return lhs._multiplied(by: rhs, rounding: .toNearestOrEven, &flags)
  }

  /// Returns the result of multiplying this value by the given value,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// This method implements the `multiplication` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value by which to multiply this value.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  /// - Returns: The product of this value and `rhs`, rounded if needed.
  @inline(always)
  public func multiplied(
    by rhs: Decimal128,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    _multiplied(by: rhs, rounding: .toNearestOrEven, &flags)
  }

  /// Returns the result of multiplying this value by the given value.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// This method implements the `multiplication` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value by which to multiply this value.
  ///   - rule: The rounding rule to use for an inexact result.
  /// - Returns: The product of this value and `rhs`, rounded if needed.
  @inline(always)
  public func multiplied(
    by rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule
  ) -> Decimal128 {
    var flags: DecimalFloatingPointStatusFlags = []
    defer { _signal(flags) }
    return _multiplied(by: rhs, rounding: .init(rule), &flags)
  }

  /// Returns the result of multiplying this value by the given value,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// This method implements the `multiplication` operation defined by the
  /// IEEE 754 specification.
  ///
  /// - Parameters:
  ///   - rhs: The value by which to multiply this value.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  /// - Returns: The product of this value and `rhs`, rounded if needed.
  @inline(always)
  public func multiplied(
    by rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) -> Decimal128 {
    _multiplied(by: rhs, rounding: .init(rule), &flags)
  }

  /// Multiplies two values
  /// and stores the result in the left-hand-side variable.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - lhs: The first value to multiply.
  ///   - rhs: The second value to multiply.
  @inline(always)
  public static func *= (lhs: inout Decimal128, rhs: Decimal128) {
    lhs = lhs * rhs
  }

  /// Multiplies this value by the given value in place,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed to the nearest representable value
  /// (ties to even).
  ///
  /// - Parameters:
  ///   - rhs: The value by which to multiply this value.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public mutating func multiply(
    by rhs: Decimal128,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self = multiplied(by: rhs, &flags)
  }

  /// Multiplies this value by the given value in place.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// - Parameters:
  ///   - rhs: The value by which to multiply this value.
  ///   - rule: The rounding rule to use for an inexact result.
  @inline(always)
  public mutating func multiply(
    by rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule
  ) {
    self = multiplied(by: rhs, rounding: rule)
  }

  /// Multiplies this value by the given value in place,
  /// accumulating status flags.
  ///
  /// The result is rounded if needed using the given rounding rule.
  ///
  /// - Parameters:
  ///   - rhs: The value by which to multiply this value.
  ///   - rule: The rounding rule to use for an inexact result.
  ///   - flags: A value that accumulates decimal floating-point arithmetic
  ///     status flags.
  @inline(always)
  public mutating func multiply(
    by rhs: Decimal128,
    rounding rule: FloatingPointRoundingRule,
    _ flags: inout DecimalFloatingPointStatusFlags
  ) {
    self = multiplied(by: rhs, rounding: rule, &flags)
  }

  /// Creates a new value from the given integer, if it can be represented
  /// exactly.
  ///
  /// For an exact result, the represented (quantum) exponent is
  /// as close to zero as possible without changing the value.
  /// If `source` can't be represented exactly after conversion,
  /// the result is `nil`.
  ///
  /// - Parameters:
  ///   - source: The integer to convert.
  @inline(always)
  public init?<T: BinaryInteger>(exactly source: T) {
    var flags: DecimalFloatingPointStatusFlags = []
    self.init(source, _rounding: .toNearestOrEven, &flags)
    if flags.contains(.inexact) { return nil }
  }
}
