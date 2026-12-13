import SwiftUI

/// Three cream cards introducing scanning, repair and stories.
struct OnboardingView: View {
    var onDone: () -> Void
    @State private var page = 0

    private let pages: [(title: String, label: String, body: String)] = [
        ("Scan Old\nPhotos", "Rapid Capture", "Lay prints down one after another. Picasa finds each photo, crops it straight and saves it — hundreds in minutes, glare-free when you need it."),
        ("Repair &\nColorize", "AI Restore", "Remove scratches and fading, sharpen faces, add natural colour and even bring a photo gently to life."),
        ("Keep Their\nStories", "Albums & People", "Write the story on the back, tag family, and share a whole album with one link anyone can download."),
    ]

    var body: some View {
        ZStack {
            Theme.cream.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    if page < pages.count - 1 {
                        Button("Skip", action: onDone)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.mutedText)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                .padding(.horizontal, 20)
                .frame(height: 50)

                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { i in
                        card(i).tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                HStack(spacing: 8) {
                    ForEach(pages.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == page ? Theme.rose : Theme.paperLine)
                            .frame(width: i == page ? 22 : 8, height: 8)
                    }
                }
                .animation(.easeInOut, value: page)
                .padding(.vertical, 16)

                Button(page == pages.count - 1 ? "Get started" : "Continue") {
                    if page < pages.count - 1 { withAnimation { page += 1 } } else { onDone() }
                }
                .buttonStyle(PillButtonStyle(background: Theme.inkText))
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
        }
    }

    private func card(_ i: Int) -> some View {
        VStack(spacing: 20) {
            Text(pages[i].title)
                .font(.system(size: 40, weight: .heavy))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.inkText)
                .minimumScaleFactor(0.7)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous)
                    .fill(Theme.ink)
                illustration(i)
                    .padding(.horizontal, 22)
                    .padding(.top, 22)
                    .padding(.bottom, 84)
                Text(pages[i].label)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.inkText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.cream))
                    .padding(.horizontal, 44)
                    .padding(.bottom, 22)
            }
            .frame(maxHeight: 440)
            Text(pages[i].body)
                .font(Theme.body(16))
                .foregroundStyle(Theme.mutedText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func illustration(_ i: Int) -> some View {
        switch i {
        case 0: ScanIllustration()
        case 1: RepairIllustration()
        default: StoryIllustration()
        }
    }
}

/// A print stack with a rose scan line sweeping across.
private struct ScanIllustration: View {
    @State private var sweep = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(0..<3, id: \.self) { k in
                    OldPrint(seed: k)
                        .frame(width: geo.size.width * 0.62, height: geo.size.height * 0.72)
                        .rotationEffect(.degrees([-10, 7, -1][k]))
                        .offset(x: CGFloat([-18, 16, 0][k]), y: CGFloat([10, -6, 0][k]))
                }
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Theme.roseBright, lineWidth: 3)
                    .frame(width: geo.size.width * 0.68, height: geo.size.height * 0.78)
                Rectangle()
                    .fill(LinearGradient(colors: [Theme.roseBright.opacity(0), Theme.roseBright.opacity(0.7), Theme.roseBright.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: geo.size.width * 0.68, height: 26)
                    .offset(y: sweep ? geo.size.height * 0.36 : -geo.size.height * 0.36)
                    .animation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: sweep)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { sweep = true }
    }
}

/// Before (cracked, faded) | after (clean, warm) split.
private struct RepairIllustration: View {
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            ZStack {
                OldPrint(seed: 3, restored: true)
                OldPrint(seed: 3, restored: false)
                    .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * split) }
                Rectangle().fill(.white).frame(width: 2).position(x: geo.size.width * split, y: geo.size.height / 2)
                Image(systemName: "chevron.left.chevron.right")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(Circle().fill(Theme.rose))
                    .position(x: geo.size.width * split, y: geo.size.height / 2)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { split = 0.75 }
            }
        }
    }
}

/// A photo with its handwritten caption and tagged people.
private struct StoryIllustration: View {
    var body: some View {
        VStack(spacing: 0) {
            OldPrint(seed: 1, restored: true)
                .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                Text("Me and Joe the day we")
                Text("each caught a trout.")
                Text("June 1985, Blockley").foregroundStyle(Theme.mutedText)
            }
            .font(Theme.handwriting(17))
            .foregroundStyle(Theme.inkText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.paper)
            HStack(spacing: -8) {
                ForEach(["M", "J", "+"], id: \.self) { s in
                    Text(s).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.rose)
                        .frame(width: 36, height: 36).background(Circle().fill(Theme.roseSoft))
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.cream)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A stylised vintage print drawn with shapes (no stock imagery).
struct OldPrint: View {
    var seed: Int
    var restored = false

    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0xF4ECD8))
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack {
                    LinearGradient(colors: restored ? [Color(hex: 0x8FB7D9), Color(hex: 0xE9D3B5)] : [Color(hex: 0xA79C8C), Color(hex: 0xC9BDA6)],
                                   startPoint: .top, endPoint: .bottom)
                    Circle().fill(restored ? Color(hex: 0xF6C97A) : Color(hex: 0xD8CDBA))
                        .frame(width: w * 0.22).position(x: w * (0.72 - CGFloat(seed % 2) * 0.4), y: h * 0.22)
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: h * 0.72))
                        p.addQuadCurve(to: CGPoint(x: w, y: h * 0.66), control: CGPoint(x: w * 0.5, y: h * (0.5 + CGFloat(seed) * 0.03)))
                        p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.closeSubpath()
                    }
                    .fill(restored ? Color(hex: 0x5E8C5A) : Color(hex: 0x7D7464))
                    // two figures
                    ForEach(0..<2, id: \.self) { k in
                        VStack(spacing: 2) {
                            Circle().fill(restored ? Color(hex: 0xE2B08F) : Color(hex: 0xB9AC98)).frame(width: w * 0.11)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(restored ? [Color(hex: 0xB8475F), Color(hex: 0x3F6E9A)][k] : Color(hex: 0x6E6658))
                                .frame(width: w * 0.16, height: h * 0.26)
                        }
                        .position(x: w * (0.38 + CGFloat(k) * 0.24), y: h * 0.66)
                    }
                    if !restored {
                        Path { p in
                            p.move(to: CGPoint(x: w * 0.1, y: h * 0.05))
                            p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.4))
                            p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.62))
                            p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.95))
                            p.move(to: CGPoint(x: w * 0.3, y: h * 0.4))
                            p.addLine(to: CGPoint(x: w * 0.55, y: h * 0.32))
                        }
                        .stroke(.white.opacity(0.85), lineWidth: 1.5)
                        Rectangle().fill(Color(hex: 0x8A6B3D).opacity(0.25)).blendMode(.multiply)
                    }
                }
                .clipShape(Rectangle())
            }
            .padding(EdgeInsets(top: 8, leading: 8, bottom: 22, trailing: 8))
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
    }
}
