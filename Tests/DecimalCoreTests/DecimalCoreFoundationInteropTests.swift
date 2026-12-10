#if FoundationInterop
import Foundation
import Testing
import DecimalCore

struct DecimalCoreFoundationInteropTests {
  @Test
  @available(anyAppleOS 26.0, *)
  func `compact result after exact conversion`() {
    // The Foundation description has 127 trailing zeros.
    let source = Decimal(string: "1e127")!
    let expected = Decimal128("1e127")!.bitPattern
    #expect(Decimal128(compacting: source).bitPattern == expected)
    #expect(Decimal128(exactly: source)?.bitPattern == expected)
  }

  @Test
  @available(anyAppleOS 26.0, *)
  func `compact result and accumulated flags after rounding`() {
    // The source is halfway between `1e34` and `1e34 + 10`.
    let source = Decimal(string: "10000000000000000000000000000000005")!
    var flags: DecimalFloatingPointStatusFlags = [.divisionByZero]
    let nearest = Decimal128(compacting: source, &flags)
    #expect(nearest.bitPattern == Decimal128("1e34")!.bitPattern)
    #expect(flags == [.divisionByZero, .inexact])
    #expect(Decimal128(exactly: source) == nil)

    flags = []
    let down = Decimal128(compacting: -source, rounding: .down, &flags)
    let expected = Decimal128("-1000000000000000000000000000000001e1")!
    #expect(down.bitPattern == expected.bitPattern)
    #expect(flags == .inexact)
  }

  @Test
  @available(anyAppleOS 26.0, *)
  func `existing exact literal overloads preserved`() {
    #expect(
      Decimal128(exactly: 1000)?.bitPattern == Decimal128("1000")!.bitPattern)
    #expect(Decimal128(exactly: 0.1) == nil)
  }

  @Test
  @available(anyAppleOS 26.0, *)
  func `exact and rounded results at exponent floor`() {
    let fixtures = [
      ("10e-129", "1e-128", inexact: false),
      ("-5e-129", "0", inexact: true),
      ("25e-129", "2e-128", inexact: true),
    ]
    for (input, output, inexact) in fixtures {
      let source = Decimal128(input)!
      let expected = Decimal(string: output)!
      #expect(Decimal(source) == expected, "\(input)")
      #expect(Decimal(exactly: source) == (inexact ? nil : expected),
        "\(input)")
    }
  }

  @Test
  @available(anyAppleOS 26.0, *)
  func `integer significand limit at exponent 127`() throws {
    // At exponent 127, `3e38` fits in `UInt128` and `4e38` exceeds its range.
    let exact = try #require(Decimal(exactly: Decimal128("-3e165")!))
    #expect(exact.sign == .minus)
    #expect(exact.exponent == 127)
    #expect(exact.significand == Decimal(string: "3e38")!)

    let overflow = Decimal128("-4e165")!
    #expect(Decimal(overflow).isNaN)
    #expect(Decimal(exactly: overflow) == nil)
  }

  @Test
  @available(anyAppleOS 26.0, *)
  func `NaN, infinity, and scaled zero conversion`() {
    #expect(Decimal128(compacting: Decimal.nan).bitPattern
      == Decimal128.nan.bitPattern)
    #expect(Decimal128(exactly: Decimal.nan) == nil)

    #expect(Decimal(Decimal128.nan).isNaN)
    #expect(Decimal(exactly: Decimal128.nan) == nil)
    #expect(Decimal(-Decimal128.infinity).isNaN)
    #expect(Decimal(exactly: -Decimal128.infinity) == nil)

    let zero = Decimal128("-0e500")!
    #expect(Decimal(zero).isZero)
    #expect(Decimal(exactly: zero)?.isZero == true)
  }
}
#endif
