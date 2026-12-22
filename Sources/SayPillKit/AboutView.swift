import AppKit
import SwiftUI

/// Someone else's work that SayPill uses, credited the way its licence asks for.
struct Credit: Identifiable {
    let name: String, by: String, use: String, license: String, source: URL, licenseURL: URL
    var id: String { name }

    private static let apache = URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!
    /// Keep this in step with Package.swift and SpeechModel.all.
    static let all = [
        Credit(name: "FluidAudio", by: "FluidInference", use: "Runs the speech models. Included unchanged.", license: "Apache 2.0",
               source: URL(string: "https://github.com/FluidInference/FluidAudio")!, licenseURL: apache),
        Credit(name: "Sparkle", by: "Andy Matuschak, the Sparkle Project and contributors", use: "Finds and installs updates. Included unchanged, except for two parts that SayPill doesn’t need.", license: "MIT and others",
               source: URL(string: "https://github.com/sparkle-project/Sparkle")!, licenseURL: URL(string: "https://github.com/sparkle-project/Sparkle/blob/2.11.0/LICENSE")!),
        Credit(name: "Cohere Transcribe 2.0 Nano", by: "Cohere and Cohere Labs", use: "A speech model. SayPill downloads it only if you choose it. FluidInference converted it for Macs (Core ML).", license: "Apache 2.0",
               source: URL(string: "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")!, licenseURL: apache),
        Credit(name: "Parakeet Ultra", by: "Moondream, based on Parakeet TDT 0.6B v3 by NVIDIA", use: "A speech model. SayPill downloads it only if you choose it. FluidInference converted it for Macs (Core ML).", license: "CC BY 4.0",
               source: URL(string: "https://huggingface.co/moondream/parakeet-ultra")!, licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")!),
    ]
    /// The full Apache licence travels inside the app, as it requires.
    static var apacheText: String? {
        Bundle.main.url(forResource: "Apache-2.0", withExtension: "txt", subdirectory: "Licenses").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

struct AboutView: View {
    static let copyright = "© 2026 Universal Everything GmbH"
    @State private var showLicense = false
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1" }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SayPill").font(.title2.weight(.semibold))
                        Text("Version \(version)").foregroundStyle(.secondary)
                        Text(Self.copyright).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Publisher") { Link("Universal Everything GmbH", destination: Links.publisher) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("SayPill’s code is public. Anyone may read, build and use it, but not to make a competing product.").font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) { Link("Source code", destination: Links.sourceCode); Link("Licence: PolyForm Shield 1.0.0", destination: Links.license) }.font(.callout)
                }
            }
            Section {
                ForEach(Credit.all) { credit in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(credit.name)
                        Text("By \(credit.by). \(credit.use)").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 14) { Link("Source", destination: credit.source); Link("Licence: \(credit.license)", destination: credit.licenseURL) }.font(.callout)
                    }.padding(.vertical, 2)
                }
                if Credit.apacheText != nil { Button("Read the Apache 2.0 Licence…") { showLicense = true } }
            } header: { Text("Made with") } footer: {
                Text("These parts belong to their authors and come without warranty. Their names don’t mean that they endorse SayPill.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.formStyle(.grouped)
        .sheet(isPresented: $showLicense) {
            VStack(spacing: 0) {
                ScrollView { Text(Credit.apacheText ?? "").font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(20) }
                Divider()
                Button("Done") { showLicense = false }.keyboardShortcut(.defaultAction).padding(14)
            }.frame(width: 600, height: 520)
        }
    }
}
