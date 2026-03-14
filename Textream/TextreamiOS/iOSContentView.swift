//
//  iOSContentView.swift
//  TextreamiOS
//

import SwiftUI
import CoreImage.CIFilterBuiltins

struct iOSContentView: View {
    @Environment(iOSTextreamService.self) private var service
    @State private var showSettings = false
    @State private var showEditor = false
    @State private var editorText = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if service.isReading {
                iOSTeleprompterView()
            } else {
                waitingView
            }
        }
        .sheet(isPresented: $showSettings) {
            iOSSettingsView()
        }
        .sheet(isPresented: $showEditor) {
            editorSheet
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Waiting View

    private var waitingView: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "text.viewfinder")
                .font(.system(size: 64))
                .foregroundStyle(.white.opacity(0.4))

            Text("Textream")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)

            if let ip = BrowserServer.localIPAddress() {
                VStack(spacing: 8) {
                    Text("Director Mode")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))

                    let directorURL = "http://\(ip):\(service.settings.directorServerPort)"

                    Text(directorURL)
                        .font(.system(size: 16, weight: .medium, design: .monospaced))
                        .foregroundStyle(.yellow.opacity(0.8))
                        .textSelection(.enabled)

                    if let qrImage = generateQRCode(from: directorURL) {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 160, height: 160)
                            .cornerRadius(12)
                            .padding(.top, 8)
                    }

                    Text("Open this URL on your Mac to control the teleprompter")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.4))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                .padding(.top, 8)
            } else {
                Text("Connect to Wi-Fi to enable Director Mode")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.4))
            }

            Spacer()

            HStack(spacing: 16) {
                Button {
                    showEditor = true
                } label: {
                    Label("Enter Text", systemImage: "square.and.pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(.white.opacity(0.12))
                        .cornerRadius(14)
                }

                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gear")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 52, height: 52)
                        .background(.white.opacity(0.08))
                        .cornerRadius(14)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    // MARK: - Editor Sheet

    private var editorSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                iOSHighlightingTextEditor(text: $editorText)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            .background(Color(white: 0.08))
            .navigationTitle("Script")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showEditor = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Play") {
                        showEditor = false
                        service.pages = [editorText]
                        service.currentPageIndex = 0
                        service.startReading(text: editorText)
                    }
                    .disabled(editorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - QR Code

    private func generateQRCode(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scale = 160.0 / outputImage.extent.width
        let scaledImage = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        guard let cgImage = context.createCGImage(scaledImage, from: scaledImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
