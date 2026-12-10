// Conversion between binary and decimal formats using Cox's unrounded scaling:
// https://research.swtch.com/fp
//
// For an "unrounded" value `u`, `u >> 2` is the integer part, bit 1 is the half
// bit, and bit 0 is the sticky bit--i.e., the OR of all lower bits.
//
// See the original reference (and accompanying proof) for details.
@usableFromInline
@frozen
internal enum _Cox { }

@available(anyAppleOS 26.0, *)
extension _Cox {
  @inlinable
  internal static func _reconstruct_pow10(
    _ x: Int
  ) -> (high: UInt128, low: UInt128) {
    precondition(x >= -4999 && x <= 4999, "Unsupported power of ten.")
    // The 'coarse' table includes a block of entries for exponents below -357
    // followed by a block of entries for exponents above 357.
    let i = x < -357 ? x &+ 5005 : x &- 358 &+ 4648
    let (q, r) = i.quotientAndRemainder(dividingBy: 56)
    var (hi, mid, lo) = unsafe _cox_coarse_pow10[unchecked: q]
    let fine = unsafe _cox_direct_pow10[unchecked: r &+ 357].0

    let ah = lo.multipliedFullWidth(by: fine).high
    let b = mid.multipliedFullWidth(by: fine)
    let c = hi.multipliedFullWidth(by: fine)
    // Form the upper two limbs of the positive correction product
    // `((mid << 128) + lo) * fine`.
    let carry: Bool
    (lo, carry) = b.low.addingReportingOverflow(ah)
    mid = b.high &+ (carry ? 1 : 0)

    // Subtract the correction product from `(hi * fine) << 256`.
    //
    // Since `fine` is nonzero and since every entry in the coarse table has
    // a nonzero low limb, we know the full correction product has at most 254
    // trailing zero bits.
    //
    // Since subtraction must borrow into `mid`, we can add `~mid` to `c.low`
    // instead of subtracting `mid` and then subtracting 1.
    let carry_: Bool
    (mid, carry_) = c.low.addingReportingOverflow(~mid)
    hi = c.high &- (carry_ ? 0 : 1)

    // Extract the leading 256 bits of the product and round up.
    //
    // The discarded 255 or 256 bits always include at least one set bit,
    // so the subtractive representation of the rounded result is
    // `(upper + 1, ~lower)`.
    if hi & (1 &<< 127) != 0 {
      return (hi &+ 1, ~mid)
    }
    let upper = hi &<< 1 | mid &>> 127
    let lower = mid &<< 1 | ~lo &>> 127
    return (upper &+ 1, ~lower)
  }

  @inlinable
  @inline(always)
  internal static func pow10(_ x: Int) -> (high: UInt128, low: UInt128) {
    if x >= -357 && x <= 357 {
      return unsafe _cox_direct_pow10[unchecked: x &+ 357]
    }
    return _reconstruct_pow10(x)
  }

  // Computes `floor(log2(10**x))` throughout the asserted range.
  @inlinable
  @inline(always)
  internal static func log2pow10(_ x: Int) -> Int {
    assert((-6176...6111).contains(x))
    return Int((Int64(x) &* 55732705) &>> 24)
  }

  // Computes `floor(log10(2**x))` throughout the asserted range.
  @inlinable
  @inline(always)
  internal static func log10pow2(_ x: Int) -> Int {
    assert((-16495...16384).contains(x))
    return Int((Int64(x) &* 20201781) &>> 26)
  }

  // Computes `floor(log10(3/4 * 2**x))` throughout the asserted range.
  @inlinable
  @inline(always)
  internal static func skewed(_ x: Int) -> Int {
    assert((-16495...16384).contains(x)) // (These are overly generous bounds.)
    return Int((Int64(x) &* 20201781 &- 8384497) &>> 26)
  }

  @inlinable
  @inline(always)
  internal static func round<
    U: FixedWidthInteger & UnsignedInteger
  >(_ u: U) -> U {
    (u &+ 1 &+ ((u &>> 2) & 1)) &>> 2
  }

  @inlinable
  @inline(always)
  internal static func round(
    isSignMinus: Bool,
    _ u: UInt128,
    _ rule: _DecimalFloatingPointRoundingRule
  ) -> UInt128 {
    let q = u &>> 2
    return q &+
      (Decimal128._roundsAway(
        isSignMinus: isSignMinus,
        significand: q,
        digit: u & 2 != 0 ? 5 : 0,
        sticky: u & 1 != 0,
        rule
      ) ? 1 : 0)
  }

  @inlinable
  internal static func trimZeros(_ x: UInt128, _ p: Int) -> (UInt128, Int) {
    // See also `Decimal128._select`.
    assert(x != 0)
    guard var x = x._quotientIfExactDividingBy10() else {
      return (x, p)
    }
    var p = p &+ 1
    if let q = x._quotientIfExactDividingBy1e32() {
      x = q
      p &+= 32
    }
    if let q = x._quotientIfExactDividingBy1e16() {
      x = q
      p &+= 16
    }
    if let q = x._quotientIfExactDividingBy1e8() {
      x = q
      p &+= 8
    }
    if let q = x._quotientIfExactDividingBy10000() {
      x = q
      p &+= 4
    }
    if let q = x._quotientIfExactDividingBy100() {
      x = q
      p &+= 2
    }
    if let q = x._quotientIfExactDividingBy10() {
      x = q
      p &+= 1
    }
    return (x, p)
  }

  @inlinable
  @inline(always)
  internal static func prescale(
    _ e: Int,
    _ p: Int
  ) -> (pm: (high: UInt128, low: UInt128), s: Int) {
    return (pow10(p), -(e &+ log2pow10(p) &+ 3))
  }

  @inlinable
  @inline(always)
  internal static func uscale(
    _ x: UInt128,
    _ scaler: (pm: (high: UInt128, low: UInt128), s: Int)
  ) -> UInt128 {
    if scaler.s >= 128 { return 1 }
    if scaler.s >= 66 {
      let hi =
        UInt64(truncatingIfNeeded: x &>> 64).multipliedFullWidth(
          by: UInt64(truncatingIfNeeded: scaler.pm.high &>> 64)).high
      let shift = scaler.s &- 64
      let divisor: UInt64 = 1 &<< shift
      // The highest 64 bits of `x.multipliedFullWidth(by: scaler.pm.high)` are
      // `hi`, `hi + 1`, or `hi + 2`.
      //
      // If dividing all three of these possibilities by `divisor` gives the
      // same quotient and nonzero remainder, then the sticky bit is set and
      // no correction is needed.
      //
      // Thus, with the estimated remainder `r = hi & (divisor &- 1)`, test:
      //
      //     (r != 0 && r < divisor) &&
      //       (r + 1 != 0 && r + 1 < divisor) &&
      //       (r + 2 != 0 && r + 2 < divisor)
      //
      // ...which can be equivalently expressed as:
      if hi & (divisor &- 1) &- 1 < divisor &- 3 {
        return UInt128(hi &>> shift) | 1
      }
    }
    var hi: UInt128
    let mid: UInt128
    (hi, mid) = x._multipliedFullWidth(by: scaler.pm.high)
    var sticky = true
    if hi & ((1 &<< scaler.s) &- 1) == 0 {
      // See Cox's discussion for justification of this approach.
      let (correction, _) = x._multipliedFullWidth(by: scaler.pm.low)
      sticky = mid &- correction > 1
      if mid < correction { hi &-= 1 }
    }
    return (hi &>> scaler.s) | (sticky ? 1 : 0)
  }

  @inlinable
  internal static func fixed(
    width: Int,
    isSignMinus: Bool,
    _ m: UInt128,
    _ e: Int,
    _ rule: _DecimalFloatingPointRoundingRule
  ) -> (d: UInt128, p: Int, inexact: Bool) {
    assert(m & (1 &<< 127) != 0 && (1...34).contains(width))
    let p = width &- 1 &- log10pow2(e &+ 127)
    let u = uscale(m, prescale(e, p))
    let d = round(isSignMinus: isSignMinus, u, rule)
    if unsafe d < ._exp10[unchecked: width] {
      return (d, -p, u & 3 != 0)
    }

    let (q, r) = u.quotientAndRemainder(dividingBy: 10)
    let u_ = q | (r != 0 ? 1 : 0)
    return (round(isSignMinus: isSignMinus, u_, rule), 1 &- p, u_ & 3 != 0)
  }

  @inlinable
  internal static func short(
    _ m: UInt128,
    _ e: Int,
    precision: Int,
    emin: Int
  ) -> (d: UInt128, p: Int, inexact: Bool) {
    assert(m & (1 &<< 127) != 0 && (2...113).contains(precision))
    let tiny = emin &- (precision &- 1)
    let z = max(128 &- precision, tiny &- e)
    assert((15...127).contains(z))
    let p: Int
    let lo: UInt128
    let half: UInt128 = 1 &<< (z &- 1)
    if m == 1 &<< 127 && e &+ 127 > emin {
      p = -skewed(e &+ z)
      lo = m &- (half &>> 1)
    } else {
      p = -log10pow2(e &+ z)
      lo = m &- half
    }
    let hi = m &+ half
    let odd = (m &>> z) & 1
    let (pm, s) = prescale(e, p)
    let ulo = lo & (1 &<< 127) != 0
      ? uscale(lo, (pm, s))
      : uscale(lo &<< 1, (pm, s &+ 1))
    let dlo = (ulo &+ odd &+ 3) &>> 2
    let dhi = (uscale(hi, (pm, s)) &- odd) &>> 2

    var d = dhi / 10
    let q: Int
    if d &* 10 >= dlo {
      (d, q) = trimZeros(d, 1 &- p)
    } else if dlo < dhi {
      let u = uscale(m, (pm, s))
      return (round(u), -p, u & 3 != 0)
    } else {
      (d, q) = (dlo, -p)
    }
    // If `q <= 0`, check whether the binary input lies on the decimal grid;
    // that is, whether `m * 2**e` is a multiple of `10**q`.
    //
    // If `q > 0`, check whether the decimal candidate lies on the binary grid;
    // that is, whether `d * 10**q` is a multiple of `2**(e + z)`.
    let inexact = q <= 0
      ? e &+ m.trailingZeroBitCount < q
      : q &+ d.trailingZeroBitCount < e &+ z
    return (d, q, inexact)
  }

  @inlinable
  @inline(always)
  internal static func parse<T: BinaryFloatingPoint>(
    _ d: UInt128,
    _ p: Int,
    precision: Int,
    emin: Int,
    emax: Int
  ) -> (magnitude: T, flags: DecimalFloatingPointStatusFlags) {
    assert(d > 0 && d < ._1e34)
    assert((2...113).contains(precision))
    let tiny = emin &- (precision &- 1)
    if p < log10pow2(tiny &- 1) &- 33 {
      return (0, .underflowInexact)
    }
    if p > log10pow2(emax &+ 1) {
      return (.infinity, .overflowInexact)
    }
    let clz = d.leadingZeroBitCount
    let lp = log2pow10(p)
    let e = min(-tiny, precision &- 128 &+ clz &- lp)
    let u = uscale(d &<< clz, prescale(e &- clz, p))

    @inline(always)
    func finish<
      U: FixedWidthInteger & UnsignedInteger
    >(_ u: U) -> (magnitude: T, flags: DecimalFloatingPointStatusFlags) {
      assert(precision &+ 3 <= U.bitWidth)
      let isTiny = e == -tiny && u < ((1 as U) &<< (precision &+ 1))
      let shift = u >= ((1 as U) &<< (precision &+ 2)) &- 2 ? 1 : 0
      let u_ = (u &>> shift) | (u & 1)
      let m = round(u_)

      let leadingBit = (1 as U) &<< (precision &- 1)
      let carry = Int(truncatingIfNeeded: m &>> precision)
      let exponent = (precision &- 1) &- (e &- shift) &+ carry
      let biasedExponent = m < leadingBit ? 0 : exponent &+ emax
      if biasedExponent > emax &+ emax {
        return (.infinity, .overflowInexact)
      }
      let magnitude = T(
        sign: .plus,
        exponentBitPattern: .init(biasedExponent),
        significandBitPattern: .init(m & (leadingBit &- 1)))
      let flags: DecimalFloatingPointStatusFlags =
        u_ & 3 == 0 ? [] : (isTiny ? .underflowInexact : .inexact)
      return (magnitude, flags)
    }

    return precision <= 61 ? finish(UInt64(truncatingIfNeeded: u)) : finish(u)
  }
}
