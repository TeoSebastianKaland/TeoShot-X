import CoreGraphics
import Testing
@testable import TeoShotKit

struct KeystrokeFormatterTests {
    @Test func plainKeysShowTheirName() {
        #expect(KeystrokeFormatter.display(keyCode: 40, modifiers: []) == "K")
        #expect(KeystrokeFormatter.display(keyCode: 18, modifiers: []) == "1")
    }

    @Test func chordsUseCanonicalModifierOrder() {
        // macOS convention: ⌃⌥⇧⌘, regardless of insertion order.
        #expect(KeystrokeFormatter.display(
            keyCode: 1, modifiers: [.command, .shift]
        ) == "⇧⌘S")
        #expect(KeystrokeFormatter.display(
            keyCode: 0, modifiers: [.command, .shift, .option, .control]
        ) == "⌃⌥⇧⌘A")
        #expect(KeystrokeFormatter.display(
            keyCode: 12, modifiers: [.command]
        ) == "⌘Q")
    }

    @Test func specialKeysUseGlyphs() {
        #expect(KeystrokeFormatter.display(keyCode: 36, modifiers: []) == "↩")
        #expect(KeystrokeFormatter.display(keyCode: 53, modifiers: []) == "⎋")
        #expect(KeystrokeFormatter.display(keyCode: 48, modifiers: [.command]) == "⌘⇥")
        #expect(KeystrokeFormatter.display(keyCode: 51, modifiers: []) == "⌫")
        #expect(KeystrokeFormatter.display(keyCode: 49, modifiers: []) == "Space")
        #expect(KeystrokeFormatter.display(keyCode: 123, modifiers: [.option]) == "⌥←")
        #expect(KeystrokeFormatter.display(keyCode: 126, modifiers: []) == "↑")
    }

    @Test func unknownKeyCodesDegradeVisibly() {
        #expect(KeystrokeFormatter.display(keyCode: 105, modifiers: [.command]) == "⌘key105")
    }

    @Test func flagsTranslateAndDropNoise() {
        #expect(KeystrokeFormatter.modifiers(
            from: [.maskCommand, .maskShift]
        ) == [.command, .shift])
        #expect(KeystrokeFormatter.modifiers(
            from: [.maskControl, .maskAlternate]
        ) == [.control, .option])
        // Caps lock, fn, and the non-coalesced bit are not chord modifiers.
        #expect(KeystrokeFormatter.modifiers(
            from: [.maskAlphaShift, .maskSecondaryFn, .maskNonCoalesced]
        ) == [])
        // Real-world combination: fn+shift+command still reads ⇧⌘.
        #expect(KeystrokeFormatter.modifiers(
            from: [.maskSecondaryFn, .maskShift, .maskCommand]
        ) == [.shift, .command])
    }

    @Test func fullPipelineFromRawFlags() {
        let modifiers = KeystrokeFormatter.modifiers(
            from: [.maskCommand, .maskShift, .maskNonCoalesced]
        )
        #expect(KeystrokeFormatter.display(keyCode: 1, modifiers: modifiers) == "⇧⌘S")
    }
}
