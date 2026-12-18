import Foundation
import RefineCore

func runHotkeyLifecycleChecks() {
    hotkeyTriggerStateMachineChecks()
    panelShortcutLifecyclePolicyChecks()
}

private func hotkeyTriggerStateMachineChecks() {
    // 1. Normal press + release fires once, and subsequent fallback timeout is ignored.
    var machine = HotkeyTriggerStateMachine()
    let token1 = machine.press(id: 1, nowMs: 1_000)
    expect(machine.state == .armed(id: 1, token: token1, deadlineEpochMs: 1_250), "press arms state machine with 250ms deadline")
    expect(machine.release(id: 1) == true, "matching release fires once")
    expect(machine.state == .idle, "release returns machine to idle")
    expect(machine.release(id: 1) == false, "duplicate release does not fire")
    expect(machine.fallbackTimeout(token: token1) == nil, "stale fallback timeout ignored after release")

    // 2. Modifier released first: fallback timeout fires once, and late release is ignored.
    let token2 = machine.press(id: 2, nowMs: 2_000)
    expect(machine.fallbackTimeout(token: token2) == 2, "fallback timeout fires armed id")
    expect(machine.state == .idle, "fallback timeout resets to idle")
    expect(machine.release(id: 2) == false, "late release after fallback timeout ignored")

    // 3. Rapid re-press invalidates previous token.
    let oldToken = machine.press(id: 1, nowMs: 3_000)
    let newToken = machine.press(id: 3, nowMs: 3_050)
    expect(oldToken != newToken, "each press gets unique token")
    expect(machine.fallbackTimeout(token: oldToken) == nil, "superseded token is ignored")
    expect(machine.release(id: 1) == false, "superseded id release is ignored")
    expect(machine.fallbackTimeout(token: newToken) == 3, "latest token fires")

    // 4. Reset clears armed state without firing.
    let resetToken = machine.press(id: 1, nowMs: 4_000)
    machine.reset()
    expect(machine.state == .idle, "reset returns to idle")
    expect(machine.fallbackTimeout(token: resetToken) == nil, "reset invalidates pending fallback")
}

private func panelShortcutLifecyclePolicyChecks() {
    // Inactive gates take precedence over everything.
    expect(
        PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: false,
            isPanelVisible: true,
            isMenuTracking: false,
            isDraftSession: false,
            preferCarbonHotkeys: true,
            carbonRegistrationSucceeded: true
        ) == .inactive,
        "disabled monitor resolves to inactive"
    )
    expect(
        PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: true,
            isPanelVisible: false,
            isMenuTracking: false,
            isDraftSession: false,
            preferCarbonHotkeys: true,
            carbonRegistrationSucceeded: true
        ) == .inactive,
        "hidden panel resolves to inactive"
    )
    expect(
        PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: true,
            isPanelVisible: true,
            isMenuTracking: true,
            isDraftSession: false,
            preferCarbonHotkeys: true,
            carbonRegistrationSucceeded: true
        ) == .inactive,
        "menu tracking forces inactive"
    )

    // Draft mode always stays local.
    expect(
        PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: true,
            isPanelVisible: true,
            isMenuTracking: false,
            isDraftSession: true,
            preferCarbonHotkeys: true,
            carbonRegistrationSucceeded: true
        ) == .localDraft,
        "draft mode uses localDraft"
    )

    // Selection mode prefers Carbon hotkeys and falls back to ephemeral tap.
    expect(
        PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: true,
            isPanelVisible: true,
            isMenuTracking: false,
            isDraftSession: false,
            preferCarbonHotkeys: true,
            carbonRegistrationSucceeded: true
        ) == .selectionCarbonHotkeys,
        "selection mode uses Carbon hotkeys when preferred and registered"
    )
    expect(
        PanelShortcutLifecyclePolicy.resolveScope(
            isEnabled: true,
            isPanelVisible: true,
            isMenuTracking: false,
            isDraftSession: false,
            preferCarbonHotkeys: true,
            carbonRegistrationSucceeded: false
        ) == .selectionEphemeralTap,
        "selection mode falls back to ephemeral tap when Carbon registration fails"
    )

    // Bindings checks.
    let selectionBindings = PanelShortcutLifecyclePolicy.bindings(isDraftSession: false, maxStyleShortcutCount: 3)
    expect(selectionBindings.count == 13, "selection bindings count: 1 esc + 4 return + 2 tab + 3 cmd + 3 styles")
    expect(selectionBindings.first?.action == .dismiss, "first binding is Esc dismiss")
    expect(selectionBindings.contains(where: { $0.action == .selectStyle(index: 2) }), "includes Cmd+3")

    let draftBindings = PanelShortcutLifecyclePolicy.bindings(isDraftSession: true, maxStyleShortcutCount: 2)
    expect(draftBindings.count == 8, "draft bindings count: 1 esc + 2 cmd-return + 3 cmd + 2 styles")
    expect(!draftBindings.contains(where: { $0.action == .cycleTone(backward: false) }), "draft omits Tab")
    expect(draftBindings.contains(where: { $0.action == .draftCommandReturn }), "draft includes Cmd+Return")
}
