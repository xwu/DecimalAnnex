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

The implementation is written in native Swift and has no dependency on Foundation.
It has been tested (outside this repository) against published corpora, and it benchmarks favorably against reference implementations.

| 'Everyday' operands<br>(ns/op)[^1] | DecimalAnnex<br>`9905721` | Intel<br>2.0U5 | Boost<br>`215bbf0` | Go fork<br>`5032fd7` | Foundation<br>macOS 26.7 |
|:-----------------------------------|--------------------------:|---------------:|-------------------:|---------------------:|-------------------------:|
| Add                                |                   **2.6** |           27.9 |             17.6   |                6.3   |                    450.2 |
| Subtract                           |                   **2.7** |           29.2 |             18.0   |                6.4   |                    455.4 |
| Multiply                           |                   **1.8** |           26.8 |              5.2   |              **1.7** |                    324.9 |
| Divide                             |                  **10.5** |           51.5 |             84.7   |               14.0   |                    930.3 |
| Fused multiply-add                 |                   **4.1** |           51.1 |             43.6   |               11.9   |                        — |
| Square root                        |                  **31.7** |           95.8 |             34.2   |             1191.7   |                        — |
| IEEE remainder                     |                   **3.5** |           19.4 |             20.4   |               10.6   |                        — |
| Round to integer, ties away        |                   **2.1** |           16.2 |             11.9   |                2.9   |                    305.9 |

| Wide operands<br>(ns/op)[^2]       | DecimalAnnex<br>`9905721` | Intel<br>2.0U5 | Boost<br>`215bbf0` | Go fork<br>`5032fd7` | Foundation<br>macOS 26.7 |
|:-----------------------------------|--------------------------:|---------------:|-------------------:|---------------------:|-------------------------:|
| Add                                |                  **18.7** |           35.3 |             27.1   |               20.1   |                    690.8 |
| Subtract                           |                  **18.9** |           36.0 |             28.0   |               20.6   |                    691.8 |
| Multiply                           |                    15.5   |           56.1 |             22.6   |             **14.2** |                    962.4 |
| Divide                             |                  **21.8** |           49.4 |             89.7   |               29.1   |                   1093.6 |
| Fused multiply-add                 |                  **29.5** |           87.8 |             61.2   |               35.4   |                        — |
| Square root                        |                  **32.6** |           99.0 |             38.6   |             1310.9   |                        — |
| IEEE remainder                     |                  **22.3** |          195.3 |             37.4   |               37.6   |                        — |
| Round to integer, ties away        |                   **5.9** |           17.4 |             23.6   |               11.3   |                    891.9 |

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
