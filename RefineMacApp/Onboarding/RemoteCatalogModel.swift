import Foundation
import RefineCore

@MainActor
@Observable
final class RemoteCatalogModel {
    private(set) var modelCatalog: RemoteModelCatalog?
    private(set) var pricingCatalog: RemotePricingCatalog?
    private(set) var isRefreshing = false
    private(set) var lastNotice: String?

    private let client: RemoteCatalogClient
    private let defaults: UserDefaults
    private(set) var dismissedKeys: Set<String>

    private enum Keys {
        static let modelETag = "refine.catalog.models.etag"
        static let pricingETag = "refine.catalog.pricing.etag"
        static let dismissed = "refine.catalog.dismissed"
    }

    init(
        client: RemoteCatalogClient = RemoteCatalogClient(),
        defaults: UserDefaults = .standard
    ) {
        self.client = client
        self.defaults = defaults
        self.dismissedKeys = Set(defaults.stringArray(forKey: Keys.dismissed) ?? [])
        self.modelCatalog = client.loadCachedModelCatalog()
        self.pricingCatalog = client.loadCachedPricingCatalog()
    }

    func refresh(manual: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        if manual {
            lastNotice = "正在刷新远程目录…"
        }
        defer { isRefreshing = false }

        let modelOutcome = await client.fetchModelCatalog(etag: defaults.string(forKey: Keys.modelETag))
        switch modelOutcome {
        case .updated(let catalog, let etag):
            modelCatalog = catalog
            if let etag { defaults.set(etag, forKey: Keys.modelETag) }
            if manual { lastNotice = "已更新至推荐目录 v\(catalog.catalogVersion)。" }
        case .notModified:
            if manual { lastNotice = "推荐目录已是最新。" }
        case .fallback(let cached, let reason):
            if let cached { modelCatalog = cached }
            if manual { lastNotice = "未获取到新目录（\(reason)），已沿用本地基线。" }
        }

        let pricingOutcome = await client.fetchPricingCatalog(etag: defaults.string(forKey: Keys.pricingETag))
        switch pricingOutcome {
        case .updated(let pricing, let etag):
            pricingCatalog = pricing
            if let etag { defaults.set(etag, forKey: Keys.pricingETag) }
        case .notModified:
            break
        case .fallback(let cached, _):
            if let cached { pricingCatalog = cached }
        }
    }

    func recommendation(for provider: ProviderPresetID, currentModel: String) -> ModelRecommendationDiff? {
        guard let modelCatalog else { return nil }
        return ModelRecommendationComparator.compare(
            providerID: provider,
            currentModel: currentModel,
            catalog: modelCatalog,
            dismissedKeys: dismissedKeys
        )
    }

    func dismiss(_ diff: ModelRecommendationDiff) {
        dismissedKeys.insert(diff.dismissKey)
        defaults.set(Array(dismissedKeys), forKey: Keys.dismissed)
    }
}
