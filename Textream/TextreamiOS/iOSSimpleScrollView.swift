//
//  iOSSimpleScrollView.swift
//  TextreamiOS
//
//  Smooth auto-scrolling teleprompter.
//  UITextView with TextKit 1 + allowsNonContiguousLayout for buttery smooth scrolling.
//  CADisplayLink at 120fps, CATransaction to bypass animations.
//

import SwiftUI
import UIKit

struct SimpleAutoScrollView: UIViewRepresentable {
    let text: String
    let font: UIFont
    let textColor: Color
    let pixelsPerSecond: CGFloat
    let isActive: Bool

    func makeUIView(context: Context) -> SmoothScrollContainer {
        SmoothScrollContainer()
    }

    func updateUIView(_ container: SmoothScrollContainer, context: Context) {
        container.update(
            text: text,
            font: font,
            textColor: UIColor(textColor),
            speed: pixelsPerSecond,
            isActive: isActive
        )
    }
}

class SmoothScrollContainer: UIView {
    // Force TextKit 1 — faster for simple display, better Bengali conjunct shaping
    private let textView = UITextView(usingTextLayoutManager: false)
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var speed: CGFloat = 60
    private var isRunning = false
    private var isUserTouching = false
    private var appliedText = ""
    private var appliedFont: UIFont?
    private var pendingUpdate: (() -> Void)?

    private let fadeLayer = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = .black
        clipsToBounds = true

        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = false
        textView.isScrollEnabled = true
        textView.showsVerticalScrollIndicator = false
        textView.showsHorizontalScrollIndicator = false
        textView.bounces = false
        textView.contentInsetAdjustmentBehavior = .never
        textView.textContainer.lineFragmentPadding = 0

        // KEY: skip layout for off-screen text — makes scrolling smooth
        textView.layoutManager.allowsNonContiguousLayout = true

        // Disable user scrolling — we handle it via CADisplayLink + pan gesture
        textView.isUserInteractionEnabled = false

        addSubview(textView)

        // Fade mask
        fadeLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.white.cgColor,
            UIColor.white.cgColor,
            UIColor.clear.cgColor
        ]
        fadeLayer.locations = [0, 0.05, 0.95, 1.0]
        layer.mask = fadeLayer

        // Tap to seek
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)

        // Pan to scroll manually
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 && bounds.height > 0 else { return }
        textView.frame = bounds
        fadeLayer.frame = bounds
        updateInsets()

        if let pending = pendingUpdate {
            pending()
            pendingUpdate = nil
        }
    }

    private func updateInsets() {
        let hPad = max(20, bounds.width * 0.06)
        textView.textContainerInset = UIEdgeInsets(
            top: 30,
            left: hPad,
            bottom: bounds.height * 0.8,
            right: hPad
        )
    }

    // MARK: - Content

    func update(text: String, font: UIFont, textColor: UIColor, speed: CGFloat, isActive: Bool) {
        self.speed = speed

        let doLayout = { self.applyText(text, font: font, color: textColor) }

        if bounds.width > 0 && bounds.height > 0 {
            doLayout()
        } else {
            pendingUpdate = doLayout
        }

        if isActive && !isRunning { startScroll() }
        else if !isActive && isRunning { stopScroll() }
    }

    private func applyText(_ text: String, font: UIFont, color: UIColor) {
        if text == appliedText && font == appliedFont {
            textView.textColor = color
            return
        }

        appliedText = text
        appliedFont = font

        textView.font = font
        textView.textColor = color
        textView.text = text

        textView.setNeedsLayout()
        textView.layoutIfNeeded()
        textView.contentOffset = .zero
    }

    // MARK: - Scroll Engine

    private var maxOffset: CGFloat {
        max(0, textView.contentSize.height - textView.bounds.height)
    }

    private func startScroll() {
        guard !isRunning else { return }
        isRunning = true
        lastTimestamp = 0
        displayLink = CADisplayLink(target: self, selector: #selector(tick))
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        displayLink?.add(to: .main, forMode: .common)
    }

    private func stopScroll() {
        isRunning = false
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !isUserTouching else { return }
        if lastTimestamp == 0 { lastTimestamp = link.timestamp; return }

        let dt = link.timestamp - lastTimestamp
        lastTimestamp = link.timestamp

        let max = maxOffset
        guard max > 0 else { return }

        let newY = min(textView.contentOffset.y + speed * CGFloat(dt), max)

        // Set offset with animations disabled — pure offset change, no implicit animation
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setAnimationDuration(0)
        textView.contentOffset.y = newY
        CATransaction.commit()
    }

    // MARK: - Tap to Seek

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: textView)
        let targetY = max(0, point.y - bounds.height * 0.15)
        let clampedY = min(targetY, maxOffset)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        textView.contentOffset.y = clampedY
        CATransaction.commit()
        lastTimestamp = 0
    }

    // MARK: - Pan to Scroll

    private var panStartOffsetY: CGFloat = 0

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            isUserTouching = true
            panStartOffsetY = textView.contentOffset.y
        case .changed:
            let translation = gesture.translation(in: self)
            let newY = max(0, min(panStartOffsetY - translation.y, maxOffset))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            textView.contentOffset.y = newY
            CATransaction.commit()
        case .ended, .cancelled:
            isUserTouching = false
            lastTimestamp = 0
        default:
            break
        }
    }
}
