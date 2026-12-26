// SPDX-License-Identifier: GPL-2.0-or-later
// Vesper Design System — Reusable Minimal UIKit Components (60 FPS A13-friendly)

import UIKit

public enum VesperButtonVariant {
    case primary
    case secondary
    case destructive
    case ghost
}

public final class VesperButton: UIButton {
    public let variant: VesperButtonVariant
    private var design: VesperDesignSystem

    public init(title: String,
                variant: VesperButtonVariant,
                design: VesperDesignSystem) {
        self.variant = variant
        self.design = design
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setTitle(title, for: .normal)
        titleLabel?.adjustsFontForContentSizeCategory = true
        layer.cornerRadius = design.radii.md
        heightAnchor.constraint(greaterThanOrEqualToConstant: design.spacing.minTouchTarget).isActive = true
        contentEdgeInsets = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        applyDesign(design)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func applyDesign(_ design: VesperDesignSystem) {
        self.design = design
        titleLabel?.font = design.typography.bodyEmphasized
        switch variant {
        case .primary:
            backgroundColor = design.colors.accent
            setTitleColor(UIColor.white, for: .normal)
            layer.borderWidth = 0
        case .secondary:
            backgroundColor = design.colors.surfaceSecondary
            setTitleColor(design.colors.textPrimary, for: .normal)
            layer.borderWidth = design.spacing.hairlineWidth
            layer.borderColor = design.colors.hairline.cgColor
        case .destructive:
            backgroundColor = design.colors.statusDanger.withAlphaComponent(0.14)
            setTitleColor(design.colors.statusDanger, for: .normal)
            layer.borderWidth = design.spacing.hairlineWidth
            layer.borderColor = design.colors.statusDanger.withAlphaComponent(0.45).cgColor
        case .ghost:
            backgroundColor = .clear
            setTitleColor(design.colors.accent, for: .normal)
            layer.borderWidth = 0
        }
        accessibilityTraits = [.button]
    }
}

public final class VesperSectionCard: UIView {
    public let stackView = UIStackView()

    public init(design: VesperDesignSystem) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = design.radii.lg
        layer.borderWidth = design.spacing.hairlineWidth
        clipsToBounds = true

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .vertical
        stackView.spacing = design.spacing.sm
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: design.spacing.md,
            leading: design.spacing.lg,
            bottom: design.spacing.md,
            trailing: design.spacing.lg
        )
        addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyDesign(design)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func applyDesign(_ design: VesperDesignSystem) {
        backgroundColor = design.colors.surface
        layer.borderColor = design.colors.hairline.cgColor
        layer.cornerRadius = design.radii.lg
        layer.borderWidth = design.spacing.hairlineWidth
    }
}

public final class VesperStatusBadge: UIView {
    public enum Tone { case neutral, positive, warning, danger }

    private let dot = UIView()
    private let label = UILabel()

    public init(text: String, tone: Tone, design: VesperDesignSystem) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = design.radii.pill
        layer.borderWidth = design.spacing.hairlineWidth

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = 4

        label.translatesAutoresizingMaskIntoConstraints = false
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 1

        addSubview(dot)
        addSubview(label)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
        update(text: text, tone: tone, design: design)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func update(text: String, tone: Tone, design: VesperDesignSystem) {
        label.text = text
        label.font = design.typography.caption
        let tint: UIColor
        switch tone {
        case .neutral: tint = design.colors.textSecondary
        case .positive: tint = design.colors.statusPositive
        case .warning: tint = design.colors.statusWarning
        case .danger: tint = design.colors.statusDanger
        }
        dot.backgroundColor = tint
        label.textColor = tint
        backgroundColor = tint.withAlphaComponent(0.12)
        layer.borderColor = tint.withAlphaComponent(0.35).cgColor
        accessibilityLabel = text
    }
}

public final class VesperHairlineSeparator: UIView {
    private var heightConstraint: NSLayoutConstraint?

    public init(design: VesperDesignSystem) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: design.spacing.hairlineWidth)
        heightConstraint?.isActive = true
        applyDesign(design)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func applyDesign(_ design: VesperDesignSystem) {
        backgroundColor = design.colors.hairline
        heightConstraint?.constant = design.spacing.hairlineWidth
    }
}

/// Zero-WebKit native empty state / security notice panel.
public final class VesperNoticeBanner: UIView {
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()

    public init(title: String, body: String, design: VesperDesignSystem) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = design.radii.md
        layer.borderWidth = design.spacing.hairlineWidth

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true

        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.text = body
        bodyLabel.numberOfLines = 0
        bodyLabel.adjustsFontForContentSizeCategory = true

        let stack = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 4
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
        applyDesign(design)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func applyDesign(_ design: VesperDesignSystem) {
        backgroundColor = design.colors.surfaceSecondary
        layer.borderColor = design.colors.hairline.cgColor
        titleLabel.font = design.typography.subheadline
        titleLabel.textColor = design.colors.textPrimary
        bodyLabel.font = design.typography.footnote
        bodyLabel.textColor = design.colors.textSecondary
    }
}
