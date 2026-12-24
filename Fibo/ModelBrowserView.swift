//
//  ModelBrowserView.swift
//  Fibo
//
//  On-device model picker: browse, download, and select MLX models.
//

import SwiftUI
import UIKit

struct ModelBrowserView: View {
    @Environment(\.fiboPalette) private var palette
    @AppStorage("localModelPath") private var localModelPath = ""
    @ObservedObject private var downloadManager = ModelDownloadManager.shared

    @ObservedObject private var readiness = ModelReadiness.shared
    @State private var showAdvanced = false
    @State private var tierFilter: CatalogModel.Tier? = nil
    @State private var modelToDelete: CatalogModel? = nil
    @State private var refreshToken = UUID()  // forces isInstalled re-evaluation

    private var visibleModels: [CatalogModel] {
        let models = ModelCatalog.models.filter { showAdvanced || $0.tier != .quality }
        guard let filter = tierFilter else { return models }
        return models.filter { $0.tier == filter }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                deviceNote
                Toggle("Show advanced models", isOn: $showAdvanced).padding(.horizontal)
                VStack(alignment: .leading, spacing: 8) {
                    Text(readiness.status).font(.caption).foregroundStyle(.secondary)
                    Button("Run generation readiness check") {
                        Task { await readiness.check(path: Configuration.LocalModel.path) }
                    }
                    .disabled(localModelPath.isEmpty || readiness.checking)
                    if readiness.checking { ProgressView("Testing generation…") }
                    #if DEBUG
                    NavigationLink("Golden Response Eval") { GoldenResponseEvaluationView() }
                    .disabled(readiness.checking)
                    #endif
                }.padding()
                tierPicker

                    .padding(.bottom, 8)

                VStack(spacing: 12) {
                    if visibleModels.isEmpty {
                        Text("Turn on “Show advanced models” above to view larger high-memory models.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    }
                    ForEach(visibleModels) { model in
                        ModelCard(
                            model: model,
                            isActive: Configuration.LocalModel.path == model.localDirectory.path,
                            downloadProgress: downloadManager.activeDownloads[model.id],
                            downloadError: downloadManager.downloadErrors[model.id],
                            onDownload: { downloadManager.startDownload(for: model) },
                            onCancel: { downloadManager.cancelDownload(for: model) },
                            onSelect: {
                                // Unload the previous model *before* switching, so an
                                // in-flight request can't load the new one and have it
                                // evicted out from under it.
                                Task {
                                    await LocalModelRuntime.unloadModel()
                                    localModelPath = model.localDirectory.path
                                    await readiness.check(path: localModelPath)
                                }
                            },
                            onDelete: { modelToDelete = model }
                        )
                    }
                }
                .id(refreshToken)
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
        .background(FiboBackdrop())
        .navigationTitle("On-Device Models")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Delete \(modelToDelete?.displayName ?? "model")?",
            isPresented: Binding(
                get: { modelToDelete != nil },
                set: { if !$0 { modelToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let model = modelToDelete {
                    try? downloadManager.uninstall(model)
                    readiness.clearVerification(for: model.localDirectory.path)
                    if Configuration.LocalModel.path == model.localDirectory.path {
                        localModelPath = ""
                        // Don't keep the deleted model's weights resident.
                        Task { await LocalModelRuntime.unloadModel() }
                    }
                    modelToDelete = nil
                    refreshToken = UUID()
                }
            }
            Button("Cancel", role: .cancel) { modelToDelete = nil }
        } message: {
            if let model = modelToDelete {
                Text("This will remove \(model.sizeString) from your device.")
            }
        }
    }

    // MARK: - Sub-views

    private var deviceNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "iphone.gen3")
                .foregroundStyle(.secondary)
            Text(
                "Fast (1B–1.7B) uses the least battery and RAM. Larger models need more memory and power. Verify generation on your iPhone or Apple silicon Mac."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
    }

    private var tierPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                TierChip(label: "All", tint: palette.accent, isSelected: tierFilter == nil) {
                    tierFilter = nil
                }
                ForEach(CatalogModel.Tier.allCases, id: \.self) { tier in
                    TierChip(label: tier.rawValue, tint: tier.tintColor, isSelected: tierFilter == tier) {
                        tierFilter = tierFilter == tier ? nil : tier
                    }
                }
            }
            .padding(.horizontal)
        }
    }
}

// MARK: - Model Card

private struct ModelCard: View {
    let model: CatalogModel
    let isActive: Bool
    let downloadProgress: ModelDownloadManager.DownloadProgress?
    let downloadError: String?
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onSelect: () -> Void
    let onDelete: () -> Void

    private var isDownloading: Bool { downloadProgress != nil }
    private var isInstalled: Bool { model.isInstalled }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header row
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.displayName)
                            .font(.headline)
                        if model.isRecommended {
                            Label("Recommended", systemImage: "checkmark.seal.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor, in: Capsule())
                                .labelStyle(.titleOnly)
                        }
                    }
                    Text("\(model.parameters) · \(model.sizeString)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                tierBadge
            }

            Text(model.description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Download progress
            if isDownloading, let progress = downloadProgress {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress.fraction)
                        .tint(model.tier.tintColor)
                    HStack {
                        Text(progress.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !progress.currentFileName.isEmpty {
                            Text(progress.currentFileName)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }

            // Error
            if let error = downloadError, !isDownloading {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // Action row
            HStack {
                Spacer()
                actionButtons
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var tierBadge: some View {
        Label(model.tier.rawValue, systemImage: model.tier.systemImage)
            .font(.caption)
            .fontWeight(.medium)
            .foregroundStyle(model.tier.tintColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(model.tier.tintColor.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private var actionButtons: some View {
        if isDownloading {
            Button("Cancel", role: .cancel, action: onCancel)
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else if isInstalled {
            HStack(spacing: 8) {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.red)

                if isActive {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(model.tier.tintColor)
                } else {
                    Button("Use", action: onSelect)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(model.tier.tintColor)
                }
            }
        } else {
            Button(action: onDownload) {
                Label("Download", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(model.tier.tintColor)
        }
    }
}

// MARK: - Tier Chip

private struct TierChip: View {
    let label: String
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : tint)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    isSelected ? tint : tint.opacity(0.12),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    NavigationStack {
        ModelBrowserView()
    }
}

struct InferenceSettingsView: View {
    @State private var config = InferenceConfig.load()

    private var maxInputLimit: Int {
        max(512, config.tokenWindow - min(config.maxOutputTokens, config.tokenWindow / 2))
    }

    private var maxOutputLimit: Int {
        min(4096, config.tokenWindow)
    }

    var body: some View {
        Form {
            Section {
                Picker("Token window", selection: $config.tokenWindow) {
                    ForEach(InferenceConfig.tokenWindowOptions, id: \.self) { size in
                        Text(size == InferenceConfig.dailyDefault.tokenWindow ? "\(size) (Default)" : "\(size)")
                            .tag(size)
                    }
                }
                InferenceIntegerStepper(
                    title: "Max input tokens", value: $config.maxInputTokens,
                    range: 512...maxInputLimit, step: 256,
                    displayValue: "\(config.effectiveInputTokens)", identifier: "MaxInputStepper")
                InferenceIntegerStepper(
                    title: "Max output tokens", value: $config.maxOutputTokens,
                    range: 256...maxOutputLimit, step: 128,
                    displayValue: "\(config.maxOutputTokens)", identifier: "MaxOutputStepper")
            } header: {
                Text("Context & Token Budget")
            } footer: {
                Text(
                    "Sets KV-cache window size, max prompt + history budget (~\(config.effectiveInputTokens * 4) chars), and max reply length. Smaller budgets save RAM and battery."
                )
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text(String(format: "%.2f", config.temperature))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $config.temperature, in: 0.0...1.5, step: 0.05)
                        .accessibilityLabel("Temperature")
                }

                InferenceIntegerStepper(
                    title: "Top-K", value: $config.topK, range: 0...100, step: 5,
                    displayValue: config.topK == 0 ? "Off" : "\(config.topK)", identifier: "TopKStepper")

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Top-P")
                        Spacer()
                        Text(String(format: "%.2f", config.topP))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $config.topP, in: 0.1...1.0, step: 0.05)
                        .accessibilityLabel("Top-P")
                }
            } header: {
                Text("Sampling")
            } footer: {
                Text(
                    "Lower temperature gives steadier factual replies; higher values add variety. Top-K and Top-P bound candidate tokens."
                )
            }

            Section {
                Button("Reset to Daily Defaults") {
                    config = .dailyDefault
                    InferenceConfig.resetToDefaults()
                }
                .disabled(config == .dailyDefault)
            } footer: {
                Text(
                    "Daily defaults: 4096 window · 2048 input · 1024 output · 0.70 temp · Top-K 40 · Top-P 0.90."
                )
            }
        }
        .scrollContentBackground(.hidden)
        .background(FiboBackdrop())
        .navigationTitle("Advanced Inference")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: config) { _, updated in
            let clean = updated.sanitized()
            if clean != updated { config = clean }
            InferenceConfig.save(clean)
        }
    }
}

/// SwiftUI Stepper recursively resolves its automatic style on Designed-for-iPhone
/// Mac builds. Keep the normal iOS control; bridge UIKit only on that destination.
private struct InferenceIntegerStepper: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let displayValue: String
    let identifier: String

    private var label: some View {
        HStack {
            Text(title)
            Spacer()
            Text(displayValue).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        if ProcessInfo.processInfo.isiOSAppOnMac {
            HStack(spacing: 12) {
                label
                NativeInferenceStepper(value: $value, range: range, step: step,
                                       title: title, displayValue: displayValue, identifier: identifier)
                    .frame(width: 94, height: 32)
            }
        } else {
            Stepper(value: $value, in: range, step: step) { label }
                .accessibilityIdentifier(identifier)
                .accessibilityValue(displayValue)
        }
    }
}

private struct NativeInferenceStepper: UIViewRepresentable {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let title: String
    let displayValue: String
    let identifier: String

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }
    func makeUIView(context: Context) -> UIStepper {
        let control = UIStepper()
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }
    func updateUIView(_ control: UIStepper, context: Context) {
        context.coordinator.value = $value
        control.minimumValue = Double(range.lowerBound)
        control.maximumValue = Double(range.upperBound)
        control.stepValue = Double(step)
        control.value = Double(value)
        control.accessibilityLabel = title
        control.accessibilityValue = displayValue
        control.accessibilityIdentifier = identifier
    }
    final class Coordinator: NSObject {
        var value: Binding<Int>
        init(value: Binding<Int>) { self.value = value }
        @objc func changed(_ control: UIStepper) { value.wrappedValue = Int(control.value) }
    }
}
