import SwiftUI
import UIKit

/// A native scroll view lets the scrubber seek by pixel, including partially visible bands.
struct EQBandScroll<Content: View>: UIViewControllerRepresentable {
    struct Command: Equatable {
        let serial: Int
        let fraction: Double
    }

    let content: Content
    let command: Command?
    let onPosition: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(content, onPosition: onPosition) }

    func makeUIViewController(context: Context) -> UIViewController {
        let container = UIViewController()
        let scroll = context.coordinator.scroll
        let hosting = context.coordinator.hosting
        container.view.backgroundColor = .clear
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.delegate = context.coordinator
        scroll.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        container.addChild(hosting)
        container.view.addSubview(scroll)
        scroll.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            hosting.view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        hosting.didMove(toParent: container)
        return container
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.hosting.rootView = content
        coordinator.hosting.view.invalidateIntrinsicContentSize()
        coordinator.onPosition = onPosition
        if let command, command != coordinator.lastCommand {
            coordinator.lastCommand = command
            let scroll = coordinator.scroll
            let maxOffset = max(0, scroll.contentSize.width - scroll.bounds.width)
            scroll.setContentOffset(CGPoint(x: maxOffset * CGFloat(command.fraction), y: 0), animated: false)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let scroll = UIScrollView()
        let hosting: UIHostingController<Content>
        var onPosition: (Double) -> Void
        var lastCommand: Command?

        init(_ content: Content, onPosition: @escaping (Double) -> Void) {
            hosting = UIHostingController(rootView: content)
            self.onPosition = onPosition
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let maxOffset = max(0, scrollView.contentSize.width - scrollView.bounds.width)
            let value = maxOffset > 0 ? min(1, max(0, scrollView.contentOffset.x / maxOffset)) : 0
            DispatchQueue.main.async { [weak self] in self?.onPosition(Double(value)) }
        }
    }
}

struct EQScrollRail: View {
    let position: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 14
            let range = max(1, geometry.size.width - 2 * inset)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.border).frame(height: 4).padding(.horizontal, inset)
                Capsule().fill(Theme.red).frame(width: 24, height: 10)
                    .offset(x: inset - 12 + range * CGFloat(position))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                seek(Double(min(1, max(0, (drag.location.x - inset) / range))))
            })
        }
        .frame(height: 44)
        .accessibilityLabel(L("Frecuencias del ecualizador", "Equalizer frequencies"))
        .accessibilityValue("\(Int(position * 100)) %")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(1, position + 0.15))
            case .decrement: seek(max(0, position - 0.15))
            @unknown default: break
            }
        }
    }
}
