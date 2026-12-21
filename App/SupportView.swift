import AppKit
import SwiftUI

/// Thank you, and a way to keep Thinktank going. Shown once, right after the first finished version, and any time
/// from Help ▸ Support Thinktank. Never nags.
struct SupportView: View {
    static let coffee = URL(string: "https://buymeacoffee.com/mikeangelo")!
    let finishedVersion: Bool
    let close: () -> Void
    @State private var shown = false

    var body: some View {
        ZStack {
            Aurora(colors: [Color(hex: "FFDD00"), Color(hex: "D97757"), Theme.accent]).ignoresSafeArea()
                .onTapGesture(perform: close)
            VStack(spacing: 26) {
                ZStack {
                    Circle().fill(Color(hex: "FFDD00").opacity(0.35)).frame(width: 120, height: 120).blur(radius: 28)
                    Circle().fill(Color(hex: "FFDD00").gradient).frame(width: 84, height: 84)
                    Image(systemName: "cup.and.saucer.fill").font(.system(size: 36, weight: .semibold)).foregroundStyle(.black.opacity(0.85))
                }
                .scaleEffect(shown ? 1 : 0.6).opacity(shown ? 1 : 0)
                .animation(.spring(response: 0.6, dampingFraction: 0.65), value: shown)

                VStack(spacing: Theme.m) {
                    Text(finishedVersion ? "You finished a version." : "Thank you for using Thinktank.")
                        .font(.system(size: 34, weight: .bold)).tracking(-0.5)
                    Text("Thinktank is free and open source, made by one person in spare hours. If it helped you think something through, a coffee keeps it going.")
                        .font(.tt(Theme.title)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
                        .frame(maxWidth: 460)
                }
                .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
                .animation(.easeOut(duration: 0.5).delay(0.15), value: shown)

                VStack(spacing: Theme.m) {
                    BigButton("Buy me a coffee", systemImage: "heart.fill", tint: Color(hex: "FFDD00"), ink: .black) {
                        NSWorkspace.shared.open(Self.coffee); close()
                    }
                    .keyboardShortcut(.defaultAction)
                    Button(finishedVersion ? "Keep thinking" : "Maybe later", action: close)
                        .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                }
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.5).delay(0.3), value: shown)
            }
            .padding(48)
        }
        .onAppear { shown = true }
    }
}
