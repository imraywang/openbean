// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// OpenBean iOS 27 Visual Language (Scheme 2 · Things 3 Glacier White × Modern Cobalt Blue):
/// - Light mode: Glacier White (#F6F7FA) + Pure White Cards (#FFFFFF) + Cobalt Blue (#2E6FE8)
/// - Dark mode: Deep Navy-Obsidian (#0E1117) + Slate Surface (#161B22) + Luminous Cobalt (#5490FF)
/// - Signal Vermilion (#E24A33 / #F26346) is reserved strictly for active recording & destructive cues.
enum BeanTheme {
    /// Adaptive dynamic UIColor helper
    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    // MARK: - Surfaces

    /// Main canvas (glacier white / deep navy-obsidian)
    static let canvas = dynamic(light: (0.965, 0.969, 0.980), dark: (0.055, 0.067, 0.090))
    /// Elevated card surface
    static let surface = dynamic(light: (1.000, 1.000, 1.000), dark: (0.086, 0.106, 0.133))
    /// Subtle nested pill / inset well
    static let well = dynamic(light: (0.925, 0.937, 0.961), dark: (0.129, 0.153, 0.200))
    /// Hairline architectural divider / card border
    static let hairline = dynamic(light: (0.882, 0.898, 0.933), dark: (0.169, 0.200, 0.259))

    // MARK: - Ink

    static let ink = dynamic(light: (0.086, 0.106, 0.149), dark: (0.941, 0.957, 0.980))
    static let inkSecondary = dynamic(light: (0.376, 0.416, 0.486), dark: (0.569, 0.612, 0.682))
    static let inkTertiary = dynamic(light: (0.549, 0.584, 0.651), dark: (0.384, 0.431, 0.510))

    // MARK: - Signal Palette

    /// Primary calm UI accent (Things 3 Modern Cobalt Blue: tabs, toggles, checkboxes, standard CTAs)
    static let accent = dynamic(light: (0.180, 0.435, 0.910), dark: (0.329, 0.565, 1.000))
    /// Reserved exclusively for active recording, LED bloom, low-battery warnings & destructive actions
    static let signal = dynamic(light: (0.886, 0.290, 0.200), dark: (0.949, 0.388, 0.275))
    /// Calm ready / decision indicator (Balanced Emerald)
    static let sage = dynamic(light: (0.165, 0.553, 0.420), dark: (0.278, 0.729, 0.569))
    /// In-case / syncing quiet background tone (Steel Blue)
    static let slate = dynamic(light: (0.322, 0.447, 0.600), dark: (0.435, 0.580, 0.761))
    /// Cloud / uploaded indicator (Mineral Teal)
    static let teal = dynamic(light: (0.125, 0.561, 0.549), dark: (0.251, 0.749, 0.733))
    /// Double-tap mark / attention highlight (Things 3 Warm Amber Gold)
    static let ochre = dynamic(light: (0.898, 0.643, 0.098), dark: (0.949, 0.729, 0.227))

    // MARK: - Typography (Pure Sans-Serif, 7-level semantic scale)

    /// Level 1 — primary page title (今天 / 记忆 / 搜索)
    static let pageTitle: Font = .system(size: 32, weight: .bold)
    /// Level 2 — hero status, detail title, primary numeric readout
    static let heroTitle: Font = .system(.title2, weight: .semibold)
    /// Level 3 — row primary title, recording clock, settings item
    static let cardTitle: Font = .system(.headline, weight: .semibold)
    /// Level 4 — long-form reading (transcript, daily narrative, AI summary)
    static let readingBody: Font = .system(.body, weight: .regular)
    /// Level 5 — list snippets, helper notes, onboarding copy, todos
    static let secondaryBody: Font = .system(.subheadline, weight: .regular)
    /// Level 6 — timestamps, durations, filter pills, device badges (tabular digits)
    static let meta: Font = .system(.footnote, weight: .medium).monospacedDigit()
    /// Level 7 — section eyebrow kicker (12pt Semibold for crisp CJK legibility)
    static let sectionKicker: Font = .system(.caption, weight: .semibold)

    // Two-tier line spacing & restrained tracking
    static let readingLineSpacing: CGFloat = 5
    static let secondaryLineSpacing: CGFloat = 3
    static let pageTitleTracking: CGFloat = -0.4
    static let heroTitleTracking: CGFloat = -0.3
    static let kickerTracking: CGFloat = 0.6

    // Compatibility aliases
    static let editorialTitle: Font = pageTitle
    static let editorialHeading: Font = heroTitle
    static let editorialBody: Font = readingBody

    // MARK: - Radii & Spacing

    static let cardRadius: CGFloat = 16
    static let innerRadius: CGFloat = 12
}

extension View {
    func beanPageTitle() -> some View {
        font(BeanTheme.pageTitle).tracking(BeanTheme.pageTitleTracking)
    }

    func beanHeroTitle() -> some View {
        font(BeanTheme.heroTitle).tracking(BeanTheme.heroTitleTracking)
    }

    func beanReadingStyle() -> some View {
        font(BeanTheme.readingBody).lineSpacing(BeanTheme.readingLineSpacing)
    }

    func beanSecondaryStyle() -> some View {
        font(BeanTheme.secondaryBody).lineSpacing(BeanTheme.secondaryLineSpacing)
    }

    func beanMetaStyle() -> some View {
        font(BeanTheme.meta)
    }

    func beanKickerStyle() -> some View {
        font(BeanTheme.sectionKicker).tracking(BeanTheme.kickerTracking)
    }
}

/// Editorial card container with warm surface, whisper-thin hairline stroke, and restrained shadow.
struct EditorialCard<Content: View>: View {
    var tint: Color? = nil
    var padding: CGFloat = 18
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous)
                    .fill(tint.map { $0.opacity(scheme == .dark ? 0.14 : 0.06) } ?? BeanTheme.surface)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.18 : 0.025), radius: 8, x: 0, y: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous)
                    .strokeBorder(tint.map { $0.opacity(0.28) } ?? BeanTheme.hairline.opacity(scheme == .dark ? 0.85 : 0.7), lineWidth: 0.5)
            }
    }
}

/// Crisp 0.5pt inset divider matching Things 3 list separation.
struct BeanHairline: View {
    var leading: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(BeanTheme.hairline.opacity(0.7))
            .frame(height: 0.5)
            .padding(.leading, leading)
    }
}

/// Small uppercase tracked section header (hardware-engraving feel).
struct SectionKicker: View {
    let title: LocalizedStringKey
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .beanKickerStyle()
                .textCase(.uppercase)
                .foregroundStyle(BeanTheme.inkSecondary)
            Spacer()
            if let trailing {
                Text(verbatim: trailing)
                    .font(BeanTheme.meta)
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        }
        .padding(.horizontal, 4)
    }
}
