import SwiftUI

/// The only place for animations: every one goes through here and is dropped while Reduce Motion is on.
/// AccessibilityTests fail on an animation call anywhere else in the app sources.
enum Motion {
    static func animation(_ animation: Animation?, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }

    /// `withAnimation` for actions; pass the view's `accessibilityReduceMotion`.
    static func perform<Result>(
        _ animation: Animation? = .default,
        reduceMotion: Bool,
        _ body: () throws -> Result
    ) rethrows -> Result {
        try withAnimation(Self.animation(animation, reduceMotion: reduceMotion), body)
    }
}

extension View {
    /// `.animation(_:value:)` that stays still while Reduce Motion is on.
    func motionAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(MotionAnimation(animation: animation, value: value))
    }

    /// `.transition(_:)` that becomes a plain appearance while Reduce Motion is on.
    func motionTransition(_ transition: AnyTransition) -> some View {
        modifier(MotionTransition(transition: transition))
    }
}

private struct MotionAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Motion.animation(animation, reduceMotion: reduceMotion), value: value)
    }
}

private struct MotionTransition: ViewModifier {
    let transition: AnyTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .identity : transition)
    }
}
