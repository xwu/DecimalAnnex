# DecimalAnnex

This module provides `Decimal128`, a 128-bit decimal floating-point type with 34 significant decimal digits defined by the [IEEE 754] specification.

[IEEE 754]: https://ieeexplore.ieee.org/document/8766229

```swift
import DecimalAnnex

let x: Decimal128 = 1/10
let y: Decimal128 = 2/10

x + y == 3/10  // true
```

`Decimal128` supports signed zeros, subnormal values, infinities, and NaNs, along with familiar operations for classification, comparison, and rounding.
It conforms to the standard library `FloatingPoint` protocol, making it usable in generic floating-point algorithms.

The module is written in native Swift and has no obligate dependency on Foundation.
Conversions to and from `Foundation.Decimal` are made available by enabling the package trait `FoundationInterop`.

This implementation has been validated against a corpus of published test suites in a [companion repository][DecimalCheck],
and it benchmarks favorably against reference implementations.

[DecimalCheck]: https://github.com/xwu/DecimalCheck

| 'Everyday' operands<br>(ns/op)[^1] | DecimalAnnex<br>`fcf9731` | Intel<br>2.0U5 | Boost<br>`0d9bab7` | Go fork<br>`5032fd7` | Foundation<br>macOS 26.7 |
|:-----------------------------------|--------------------------:|---------------:|-------------------:|---------------------:|-------------------------:|
| Add                                |                   **2.2** |           28.8 |             13.6   |                5.3   |                    455.0 |
| Subtract                           |                   **2.2** |           29.6 |             14.0   |                5.3   |                    462.6 |
| Multiply                           |                     1.9   |           27.0 |              4.6   |              **1.6** |                    327.0 |
| Divide                             |                  **10.6** |           52.0 |             82.3   |               13.3   |                    932.4 |
| Fused multiply-add                 |                   **3.4** |           51.0 |             39.7   |               10.8   |                        — |
| Square root                        |                  **32.6** |           97.0 |             37.3   |             1186.1   |                        — |
| IEEE remainder                     |                   **3.2** |           19.7 |             20.9   |                9.6   |                        — |
| Round to integer, ties away        |                   **2.1** |           16.5 |             12.3   |                3.0   |                    313.1 |

| Wide operands<br>(ns/op)[^2]       | DecimalAnnex<br>`fcf9731` | Intel<br>2.0U5 | Boost<br>`0d9bab7` | Go fork<br>`5032fd7` | Foundation<br>macOS 26.7 |
|:-----------------------------------|--------------------------:|---------------:|-------------------:|---------------------:|-------------------------:|
| Add                                |                  **15.1** |           35.9 |             22.6   |               19.1   |                    700.7 |
| Subtract                           |                  **15.2** |           35.8 |             22.9   |               19.3   |                    700.0 |
| Multiply                           |                  **13.2** |           56.0 |             19.5   |               13.7   |                    956.4 |
| Divide                             |                  **21.4** |           48.9 |             83.5   |               27.8   |                   1095.0 |
| Fused multiply-add                 |                  **24.3** |           89.2 |             55.6   |               34.6   |                        — |
| Square root                        |                  **32.4** |           98.7 |             39.6   |             1305.3   |                        — |
| IEEE remainder                     |                  **22.5** |          196.4 |             38.1   |               36.7   |                        — |
| Round to integer, ties away        |                   **6.0** |           17.5 |             23.3   |               11.1   |                    915.1 |

[^1]: Each operand pool contains 65,536 signed values, with independently shuffled copies for the second and third operands.
      (Square root uses the operand’s magnitude.)
      Tables show median nanoseconds per operation (ns/op) on Apple M2 Pro sampled in full batches of 4,096 operations.
      'Everyday' operands are sampled from: amounts in cents (50%), whole numbers (25%),
      and fractions of magnitude less than one with 2–8 decimal places (25%).
[^2]: Wide operands have 17–34 significand digits.
      In 7/8 of draws, the adjusted exponent is sampled uniformly from −6 through +16;
      in 7/64, the adjusted exponent is sampled uniformly from −24 through +64; and
      in 1/64, the quantum exponent is sampled uniformly from −6176 through +6111.

## Representation

Decimal floating-point values have a *quantum*: the power of ten associated with their integer significand (coefficient).
This distinguishes representations such as `1.0` and `1.00` that compare equal to each other and hash identically.
For arithmetic operations, IEEE 754 "preferred exponent" rules determine the representation of their results;
use `quantized(by:)` to select a quantum explicitly.

To avoid loss of precision and preserve meaningful trailing zeros, `Decimal128` doesn't conform to `ExpressibleByFloatLiteral`.
Instead, values can be created using decimal float literals by calling a macro,
which will also warn if creating a value from the literal argument requires inexact rounding.

```swift
let a = #Decimal128(1.0)
let b = #Decimal128(1.00)

print(a)                // 1.0
print(b)                // 1.00
a == b                  // true
a.quantum == b.quantum  // false
```

You can omit the macro (and its dependencies) by disabling the package trait `Macros`.

## Rounding direction and status flags

Operations that may round their result can take a `FloatingPointRoundingRule` argument for non-default rounding direction.
Callers can also provide an `inout` value to accumulate IEEE floating-point arithmetic status flags.
The flags distinguish invalid operations, division by zero, overflow, underflow, and inexact results.

```swift
var flags: DecimalFloatingPointStatusFlags = []
_ = (1 as Decimal128).divided(by: 3, rounding: .toNearestOrEven, &flags)

flags.contains(.inexact)  // true
```
