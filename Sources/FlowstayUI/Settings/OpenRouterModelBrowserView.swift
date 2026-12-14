import FlowstayCore
import SwiftUI

// MARK: - Model Browser Sheet

enum ModelPriceTier: String, CaseIterable {
    case all = "All"
    case free = "Free"
    case budget = "Budget" // < $0.50/M
    case standard = "Standard" // $0.50 - $5/M
    case premium = "Premium" // > $5/M

    var label: String {
        rawValue
    }
}

enum ModelSortOption: String, CaseIterable {
    case name = "Name"
    case priceLow = "Price: Low to High"
    case priceHigh = "Price: High to Low"
    case contextLength = "Context Length"

    var label: String {
        rawValue
    }
}

struct OpenRouterModelBrowserView: View {
    @Bindable var appState: AppState
    @ObservedObject var modelCache: OpenRouterModelCache
    let onDismiss: () -> Void

    @State private var searchText = ""
    @State private var selectedProvider: String = "All"
    @State private var selectedPriceTier: ModelPriceTier = .all
    @State private var sortOption: ModelSortOption = .name

    private var providers: [String] {
        var providerSet = Set<String>()
        for model in modelCache.models where model.isTextModel {
            providerSet.insert(model.providerName)
        }
        return ["All"] + providerSet.sorted()
    }

    private var filteredModels: [OpenRouterModel] {
        var models = modelCache.models.filter(\.isTextModel)

        // Search filter
        if !searchText.isEmpty {
            models = models.filter {
                $0.name.localizedCaseInsensitiveContains(searchText) ||
                    $0.id.localizedCaseInsensitiveContains(searchText)
            }
        }

        // Provider filter
        if selectedProvider != "All" {
            models = models.filter { $0.providerName == selectedProvider }
        }

        // Price tier filter
        models = filterByPriceTier(models)

        // Sort
        models = sortModels(models)

        return models
    }

    private func filterByPriceTier(_ models: [OpenRouterModel]) -> [OpenRouterModel] {
        switch selectedPriceTier {
        case .all:
            models
        case .free:
            models.filter(\.isFree)
        case .budget:
            models.filter { !$0.isFree && getPriceValue($0) < 0.5 }
        case .standard:
            models.filter {
                let price = getPriceValue($0)
                return !$0.isFree && price >= 0.5 && price <= 5.0
            }
        case .premium:
            models.filter { !$0.isFree && getPriceValue($0) > 5.0 }
        }
    }

    private func getPriceValue(_ model: OpenRouterModel) -> Double {
        guard let promptPrice = Double(model.pricing.prompt),
              let completionPrice = Double(model.pricing.completion)
        else {
            return 0
        }
        return (promptPrice + completionPrice) / 2.0 * 1_000_000
    }

    private func sortModels(_ models: [OpenRouterModel]) -> [OpenRouterModel] {
        switch sortOption {
        case .name:
            models.sorted { $0.name < $1.name }
        case .priceLow:
            models.sorted { getPriceValue($0) < getPriceValue($1) }
        case .priceHigh:
            models.sorted { getPriceValue($0) > getPriceValue($1) }
        case .contextLength:
            models.sorted { $0.contextLength > $1.contextLength }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Choose a Model")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            // Search and filters
            VStack(spacing: 12) {
                // Search bar
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search models...", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                // Filter row
                HStack(spacing: 12) {
                    // Price tier picker
                    Picker("Price", selection: $selectedPriceTier) {
                        ForEach(ModelPriceTier.allCases, id: \.self) { tier in
                            Text(tier.label).tag(tier)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 120)

                    // Provider picker
                    Picker("Provider", selection: $selectedProvider) {
                        ForEach(providers, id: \.self) { provider in
                            Text(provider).tag(provider)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 150)

                    Spacer()

                    // Sort picker
                    Picker("Sort", selection: $sortOption) {
                        ForEach(ModelSortOption.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 160)
                }

                // Results count
                HStack {
                    Text("\(filteredModels.count) models")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)

            Divider()

            // Model list
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(filteredModels) { model in
                        ModelRowView(
                            model: model,
                            isSelected: appState.selectedOpenRouterModelId == model.id,
                            onSelect: {
                                appState.selectedOpenRouterModelId = model.id
                                onDismiss()
                            }
                        )
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
        .frame(width: 600, height: 500)
    }
}

struct ModelRowView: View {
    let model: OpenRouterModel
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                // Selection indicator
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .font(.system(size: 18))

                // Model info
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)

                        if model.isFree {
                            Text("Free")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }

                    HStack(spacing: 8) {
                        Text(model.providerName)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text("•")
                            .foregroundStyle(.secondary)

                        Text(model.contextLengthFormatted)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if !model.isFree, let price = model.pricePerMillionTokens {
                            Text("•")
                                .foregroundStyle(.secondary)
                            Text(price)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Spacer()
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}
