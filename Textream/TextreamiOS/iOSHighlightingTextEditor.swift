//
//  iOSHighlightingTextEditor.swift
//  TextreamiOS
//

import SwiftUI

struct iOSHighlightingTextEditor: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.font = UIFont.systemFont(ofSize: 18, weight: .medium)
        textView.textColor = .white
        textView.backgroundColor = .clear
        textView.tintColor = UIColor(red: 0.98, green: 0.8, blue: 0.08, alpha: 1)
        textView.autocorrectionType = .no
        textView.spellCheckingType = .no
        textView.keyboardAppearance = .dark
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 4, bottom: 12, right: 4)
        textView.text = text
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String

        init(text: Binding<String>) {
            _text = text
        }

        func textViewDidChange(_ textView: UITextView) {
            text = textView.text
        }
    }
}
