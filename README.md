# ZTronSymbolsClassifier

A Swift port of [detexify-hs-backend](https://github.com/kirel/detexify-hs-backend), the Haskell backend of Detexify. It learns hand-drawn symbols and ranks the ones it knows by how well they match a new drawing. [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) holds the original's licence.

## Known defects

These defects are known and not fixed yet.

1. **One sample of the wrong type makes every later `classify` crash.** `classify(sampleType:unknown:)` compares the samples as the type it is given, and stops the app with a message at a sample of another type that isn't a subclass of it. `train` accepts any `Sample` and can't check, because only `classify` knows the type. Once such a sample is trained, every `classify` crashes until `removeAllSamples()` takes out all the samples. There is no way to remove just one.

2. **An identifier that isn't equal to itself, such as `Double.nan`, breaks the classifier.** Nothing checks for one. Each `train` with it starts a new class that holds just that sample, so `samplelimit` never applies, and `classify` returns the identifier once for every such sample. When `ID` is `Comparable`, it also spoils the order of equal scores. Classes trained in the order 2, NaN, 1 with equal scores come back as 2, NaN, 1, though 1 should come before 2.

3. **Samples prepared by an earlier `sanitize()` can differ from those it prepares now.** It used to run its steps in a different order from the original's and to turn gentle curves into straight lines. A sample stored after an earlier version prepared it is now compared with drawings prepared differently. It can't be turned back into a raw stroke to be prepared again, so it has to be drawn again; keep raw strokes from now on. This applies to the fixtures `A1`–`A3`, `N1`–`N3` and `S1`–`S3` that `test_classifier_training` trains, in [ZTronSymbolsClassifierTests.swift](Tests/ZTronSymbolsClassifierTests/ZTronSymbolsClassifierTests.swift). They were added already prepared, in March 2025; only `A4` is raw.

4. **`sanitize()` treats points closer than 1e-10 as one, whatever the size of the drawing.** As in the original, it merges them before it scales the drawing to the unit square. So a very small drawing can lose points that the same drawing at a larger size keeps. Only points less than 1e-10 apart in the input are affected.

5. **The internal `redistribute(step:)` can put far more points than `length / step`.** Where the coordinates are so large that a step can't move one of them, each point it puts moves along the other axis only. A segment of length 4 at x ≈ 10¹⁶, walked in steps of 0.25, gets 11,157 points instead of about 16. The original never ends there. `sanitize()` walks only strokes inside the unit square, where this can't happen.

6. **The crash tests run only on macOS with Swift 6.2 or later, and not under a sanitizer.** They are [PreconditionTests.swift](Tests/ZTronSymbolsClassifierTests/PreconditionTests.swift) and the `CrashRegressionTests` suite in [RegressionTests.swift](Tests/ZTronSymbolsClassifierTests/RegressionTests.swift). Elsewhere they aren't compiled, and under a sanitizer, as with `swift test --sanitize=thread`, they're skipped.
