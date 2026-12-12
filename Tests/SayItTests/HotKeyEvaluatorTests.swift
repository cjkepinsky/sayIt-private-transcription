import XCTest
@testable import SayIt

final class HotKeyEvaluatorTests: XCTestCase {
    func testControlCommandOptionRequiresCurrentFullCombination() {
        let currentState = KeyState(
            leftCommandDown: true,
            leftControlDown: true,
            leftOptionDown: true
        )

        XCTAssertTrue(
            HotKeyEvaluator.isPressed(
                hotKey: .controlCommandOption,
                polledState: currentState,
                eventState: .empty
            )
        )
    }

    func testEventStateCanRecoverShortcutWhenPollingSeesNoShortcutKeys() {
        let eventState = KeyState(
            leftCommandDown: true,
            leftControlDown: true,
            leftOptionDown: true
        )

        XCTAssertTrue(
            HotKeyEvaluator.isPressed(
                hotKey: .controlCommandOption,
                polledState: .empty,
                eventState: eventState
            )
        )
    }

    func testMultiModifierShortcutsIgnoreStaleEventStateWhenOnlyPartOfShortcutIsCurrentlyDown() {
        let cases: [(hotKey: GlobalHotKey, staleEventState: KeyState, currentState: KeyState)] = [
            (
                .controlCommand,
                KeyState(leftCommandDown: true, leftControlDown: true),
                KeyState(leftCommandDown: true)
            ),
            (
                .controlOption,
                KeyState(leftControlDown: true, leftOptionDown: true),
                KeyState(leftOptionDown: true)
            ),
            (
                .commandOption,
                KeyState(leftCommandDown: true, leftOptionDown: true),
                KeyState(leftOptionDown: true)
            ),
            (
                .controlCommandOption,
                KeyState(leftCommandDown: true, leftControlDown: true, leftOptionDown: true),
                KeyState(leftOptionDown: true)
            ),
            (
                .controlLeftShift,
                KeyState(leftControlDown: true, leftShiftDown: true),
                KeyState(leftShiftDown: true)
            )
        ]

        for testCase in cases {
            XCTAssertFalse(
                HotKeyEvaluator.isPressed(
                    hotKey: testCase.hotKey,
                    polledState: testCase.currentState,
                    eventState: testCase.staleEventState
                ),
                "\(testCase.hotKey.displayName) should require all current keys, not stale events."
            )
        }
    }

    func testRightOptionStillWorksWhenConfiguredDirectly() {
        let currentState = KeyState(rightOptionDown: true)

        XCTAssertTrue(
            HotKeyEvaluator.isPressed(
                hotKey: .rightOption,
                polledState: currentState,
                eventState: .empty
            )
        )
    }

    func testLeftControlEscapeRequiresBothKeys() {
        XCTAssertFalse(
            HotKeyEvaluator.isPressed(
                hotKey: .leftControlEscape,
                polledState: KeyState(leftControlDown: true),
                eventState: .empty
            )
        )
        XCTAssertFalse(
            HotKeyEvaluator.isPressed(
                hotKey: .leftControlEscape,
                polledState: KeyState(escapeDown: true),
                eventState: .empty
            )
        )
        XCTAssertTrue(
            HotKeyEvaluator.isPressed(
                hotKey: .leftControlEscape,
                polledState: KeyState(leftControlDown: true, escapeDown: true),
                eventState: .empty
            )
        )
    }

    func testControlAloneNeverMatchesAConfiguredShortcut() {
        let controlOnlyStates = [
            KeyState(leftControlDown: true),
            KeyState(rightControlDown: true)
        ]

        for hotKey in GlobalHotKey.allCases {
            for controlOnlyState in controlOnlyStates {
                XCTAssertFalse(
                    HotKeyEvaluator.isPressed(
                        hotKey: hotKey,
                        polledState: controlOnlyState,
                        eventState: .empty
                    ),
                    "Control alone must not activate \(hotKey.displayName)."
                )
            }
        }
    }

    func testHotKeyRequiresTwoConsecutivePressedSamples() {
        var evaluator = StableHotKeyPressEvaluator()

        XCTAssertFalse(evaluator.update(isPressed: true))
        XCTAssertTrue(evaluator.update(isPressed: true))
        XCTAssertTrue(evaluator.update(isPressed: true))
    }

    func testReleaseResetsStablePressRequirement() {
        var evaluator = StableHotKeyPressEvaluator()

        XCTAssertFalse(evaluator.update(isPressed: true))
        XCTAssertFalse(evaluator.update(isPressed: false))
        XCTAssertFalse(evaluator.update(isPressed: true))
        XCTAssertTrue(evaluator.update(isPressed: true))
    }

    func testTransientPressedSampleDoesNotActivateAfterRelease() {
        var evaluator = StableHotKeyPressEvaluator()

        XCTAssertFalse(evaluator.update(isPressed: true))
        XCTAssertFalse(evaluator.update(isPressed: false))
        XCTAssertEqual(evaluator.consecutivePressedSamples, 0)
    }
}
