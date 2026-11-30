import SwiftUI
import LiftCore

/// Swipe left on a card to show Remove, as a `List` row's swipe action would,
/// for a card that lives in an `AdaptiveGrid` rather than a `List`.
///
/// `.swipeActions` exists only inside a `List`, and the shopping list is built
/// from `AdaptiveScrollPage` and `AdaptiveGrid` like every other wide-screen
/// page (CLAUDE.md, "Large screens"), so the swipe is drawn here. The drag is
/// simultaneous with the page's scrolling and acts only when it is more
/// sideways than up or down, so a vertical scroll that starts on a card still
/// scrolls. A swipe past twice the button's width removes at once, as Mail's
/// does; a shorter one leaves Remove showing until it is tapped or the card is
/// tapped or swiped back.
///
/// Remove is also an accessibility action, so VoiceOver and Switch Control
/// reach it without a swipe, and the caller gives the card a context menu for a
/// pointer.
struct SwipeToRemove: ViewModifier {
    let action: () -> Void

    @State private var offset: CGFloat = 0
    @State private var open = false

    private let buttonWidth: CGFloat = 88

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            // While Remove shows, the card does not take taps: a tap on it
            // closes Remove (below) rather than ticking the line underneath.
            .allowsHitTesting(!open)
            // Over the card's own frame, which `offset` does not move, so the
            // button sits in the space the card slid out of, and on top of
            // everything else in it.
            .overlay(alignment: .trailing) {
                if offset < 0 {
                    Button(role: .destructive) {
                        remove()
                    } label: {
                        Text("Remove")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: max(buttonWidth, -offset))
                            .frame(maxHeight: .infinity)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .gesture(TapGesture().onEnded { settle(open: false) }, including: open ? .all : .subviews)
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                        offset = min(0, (open ? -buttonWidth : 0) + drag.translation.width)
                    }
                    .onEnded { drag in
                        guard abs(drag.translation.width) > abs(drag.translation.height) else {
                            settle(open: open)
                            return
                        }
                        let reached = (open ? -buttonWidth : 0) + drag.translation.width
                        if reached < -buttonWidth * 2 {
                            remove()
                        } else {
                            settle(open: reached < -buttonWidth / 2)
                        }
                    }
            )
            .accessibilityAction(named: "Remove") { action() }
    }

    private func settle(open now: Bool) {
        withAnimation(.snappy) {
            open = now
            offset = now ? -buttonWidth : 0
        }
    }

    private func remove() {
        open = false
        offset = 0
        action()
    }
}

extension View {
    func swipeToRemove(_ action: @escaping () -> Void) -> some View {
        modifier(SwipeToRemove(action: action))
    }
}
