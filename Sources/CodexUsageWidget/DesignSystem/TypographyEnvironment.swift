import SwiftUI

private struct TypographyTokensEnvironmentKey: EnvironmentKey {
    static let defaultValue = ResolvedTypographyTokens.default
}

extension EnvironmentValues {
    var typography: ResolvedTypographyTokens {
        get { self[TypographyTokensEnvironmentKey.self] }
        set { self[TypographyTokensEnvironmentKey.self] = newValue }
    }
}

private struct AppTypographyEnvironmentModifier: ViewModifier {
    let sizeLevel: AppFontSizeLevel
    let weightLevel: AppFontWeightLevel
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        content.environment(
            \.typography,
            ResolvedTypographyTokens.resolve(
                sizeLevel: sizeLevel,
                weightLevel: weightLevel,
                legibilityWeight: legibilityWeight
            )
        )
    }
}

private struct AppTextRoleModifier: ViewModifier {
    let role: AppTextRole
    let design: Font.Design?
    @Environment(\.typography) private var typography

    @ViewBuilder
    func body(content: Content) -> some View {
        if role.usesMonospacedDigits {
            content
                .font(typography.font(role, design: design))
                .monospacedDigit()
        } else {
            content
                .font(typography.font(role, design: design))
        }
    }
}

extension View {
    func appTypography(
        sizeLevel: AppFontSizeLevel,
        weightLevel: AppFontWeightLevel
    ) -> some View {
        modifier(
            AppTypographyEnvironmentModifier(
                sizeLevel: sizeLevel,
                weightLevel: weightLevel
            )
        )
    }

    func appFont(
        _ role: AppTextRole,
        design: Font.Design? = nil
    ) -> some View {
        modifier(AppTextRoleModifier(role: role, design: design))
    }
}
