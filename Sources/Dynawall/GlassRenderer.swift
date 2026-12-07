// Dynawall · by Neoblizz7x
// Universal Glass Rendering Engine – shared abstraction, manager, and system backend.
// Shared renderer abstraction, settings, preference resolution, and native / Metal backends.

import Foundation
import SwiftUI
import AppKit
import Metal
import Combine

// MARK: - Renderer type & quality

/// Which glass backend is active for a surface.
enum GlassRendererType: String, Codable, CaseIterable, Identifiable {
    case system     // NSVisualEffectView / WindowServer
    case liquid     // Dynawall Liquid Engine (Metal)
    case none       // glass disabled
    case automatic  // capability-based selection with configured fallback

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:    return "System Frosted Glass"
        case .liquid:    return "Dynawall Liquid Engine"
        case .none:      return "Off"
        case .automatic: return "Automatic"
        }
    }

    var shortTitle: String {
        switch self {
        case .system:    return "System"
        case .liquid:    return "Liquid"
        case .none:      return "Off"
        case .automatic: return "Auto"
        }
    }
}

/// Quality preset for the Liquid Engine (and future adaptive path).
enum GlassQuality: String, Codable, CaseIterable, Identifiable {
    case performance
    case high
    case maximum
    case automatic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .performance: return "Performance"
        case .high:        return "High"
        case .maximum:     return "Maximum"
        case .automatic:   return "Automatic"
        }
    }
}

// MARK: - Global glass settings (persisted)

/// User-facing global glass configuration. Survives restarts via SettingsStore.
struct GlassSettings: Codable, Equatable {
    /// Master switch. When false, no glass is rendered regardless of per-mod settings.
    var enabled: Bool = true

    /// Preferred global backend. Mods that inherit use this.
    var renderer: GlassRendererType = .system

    /// Quality for the Liquid Engine (ignored by system backend).
    var quality: GlassQuality = .high

    /// Feature toggles (Liquid Engine; system backend ignores most of these).
    var enableRefraction: Bool = true
    var enableDynamicLighting: Bool = true
    var enableChromaticDispersion: Bool = false
    var enableFluidDistortion: Bool = false
    var enableCaustics: Bool = false
    var enableEdgeHighlights: Bool = true
    var enableAdaptiveQuality: Bool = true
    var enableAutomaticFallback: Bool = true

    /// Performance limits (Liquid Engine).
    var maxActiveSurfaces: Int = 8
    var maxRenderScale: Double = 1.0
    var maxBlurRadius: Double = 48
    var maxAnimationRate: Double = 30
    var gpuTimeBudgetMs: Double = 4.0
    var pauseWhenHidden: Bool = true

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, renderer, quality
        case enableRefraction, enableDynamicLighting, enableChromaticDispersion
        case enableFluidDistortion, enableCaustics, enableEdgeHighlights
        case enableAdaptiveQuality, enableAutomaticFallback
        case maxActiveSurfaces, maxRenderScale, maxBlurRadius, maxAnimationRate
        case gpuTimeBudgetMs, pauseWhenHidden
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled                 = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        renderer                = try c.decodeIfPresent(GlassRendererType.self, forKey: .renderer) ?? .system
        quality                 = try c.decodeIfPresent(GlassQuality.self, forKey: .quality) ?? .high
        enableRefraction        = try c.decodeIfPresent(Bool.self, forKey: .enableRefraction) ?? true
        enableDynamicLighting   = try c.decodeIfPresent(Bool.self, forKey: .enableDynamicLighting) ?? true
        enableChromaticDispersion = try c.decodeIfPresent(Bool.self, forKey: .enableChromaticDispersion) ?? false
        enableFluidDistortion   = try c.decodeIfPresent(Bool.self, forKey: .enableFluidDistortion) ?? false
        enableCaustics          = try c.decodeIfPresent(Bool.self, forKey: .enableCaustics) ?? false
        enableEdgeHighlights    = try c.decodeIfPresent(Bool.self, forKey: .enableEdgeHighlights) ?? true
        enableAdaptiveQuality   = try c.decodeIfPresent(Bool.self, forKey: .enableAdaptiveQuality) ?? true
        enableAutomaticFallback = try c.decodeIfPresent(Bool.self, forKey: .enableAutomaticFallback) ?? true
        maxActiveSurfaces       = try c.decodeIfPresent(Int.self, forKey: .maxActiveSurfaces) ?? 8
        maxRenderScale          = try c.decodeIfPresent(Double.self, forKey: .maxRenderScale) ?? 1.0
        maxBlurRadius           = try c.decodeIfPresent(Double.self, forKey: .maxBlurRadius) ?? 48
        maxAnimationRate        = try c.decodeIfPresent(Double.self, forKey: .maxAnimationRate) ?? 30
        gpuTimeBudgetMs         = try c.decodeIfPresent(Double.self, forKey: .gpuTimeBudgetMs) ?? 4.0
        pauseWhenHidden         = try c.decodeIfPresent(Bool.self, forKey: .pauseWhenHidden) ?? true
    }

    static let `default` = GlassSettings()
}

// MARK: - Per-surface / per-mod glass configuration (extends existing GlassConfig)

/// How a mod or node requests a renderer relative to the global setting.
enum GlassRendererPreference: String, Codable, CaseIterable, Identifiable {
    case inherit   // use global
    case system
    case liquid
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inherit: return "Follow Global"
        case .system:  return "System Frosted"
        case .liquid:  return "Dynawall Liquid"
        case .none:    return "Disabled"
        }
    }
}

// MARK: - Runtime configuration passed to renderers

struct GlassConfiguration: Equatable {
    var material: GlassConfig
    var renderer: GlassRendererType
    var quality: GlassQuality
    var settings: GlassSettings

    static func resolved(
        material: GlassConfig?,
        preference: GlassRendererPreference = .inherit,
        global: GlassSettings
    ) -> GlassConfiguration? {
        guard global.enabled else { return nil }

        let mat = material ?? GlassConfig.preset(.frosted)
        guard mat.isOn || preference != .none else { return nil }

        let chosen: GlassRendererType
        switch preference {
        case .none:
            return nil
        case .system:
            chosen = .system
        case .liquid:
            chosen = global.enableAutomaticFallback
                ? GlassRendererManager.shared.bestAvailable(preferring: .liquid)
                : .liquid
        case .inherit:
            if global.renderer == .automatic {
                chosen = GlassRendererManager.shared.bestAvailable(preferring: .automatic)
            } else if global.renderer == .liquid && global.enableAutomaticFallback {
                chosen = GlassRendererManager.shared.bestAvailable(preferring: .liquid)
            } else {
                chosen = global.renderer
            }
        }

        if chosen == .none { return nil }

        return GlassConfiguration(
            material: mat,
            renderer: chosen,
            quality: global.quality,
            settings: global
        )
    }
}

struct GlassRenderEnvironment {
    /// Approximate size of the surface in points.
    var size: CGSize = .zero
    /// Display scale (backing scale factor).
    var scale: CGFloat = 2
    /// Whether the wallpaper / surface is currently visible.
    var isVisible: Bool = true
    /// Optional surface identifier for multi-surface bookkeeping.
    var surfaceID: UUID? = nil
}

// MARK: - Renderer protocol

protocol GlassRenderer: AnyObject {
    var rendererType: GlassRendererType { get }
    var isReady: Bool { get }

    func prepare(configuration: GlassConfiguration, environment: GlassRenderEnvironment) throws
    func update(configuration: GlassConfiguration)
    func releaseResources()
}

// MARK: - System backend (wraps existing NSVisualEffectView path)

/// Thin adapter around the existing EffectBlur / GlassBlur / GlassBackground machinery.
/// Does not own views; those remain in the SwiftUI hierarchy. This class exists so the
/// manager can treat system and liquid backends uniformly and perform safe switching.
final class SystemGlassRenderer: GlassRenderer {
    let rendererType: GlassRendererType = .system
    private(set) var isReady = false
    private var lastConfig: GlassConfiguration?

    func prepare(configuration: GlassConfiguration, environment: GlassRenderEnvironment) throws {
        // System path needs no GPU resources. Mark ready immediately.
        lastConfig = configuration
        isReady = true
    }

    func update(configuration: GlassConfiguration) {
        lastConfig = configuration
    }

    func releaseResources() {
        lastConfig = nil
        isReady = false
    }
}

// MARK: - Liquid backend (Stage 3 foundation)

/// Metal-backed Liquid Glass renderer.
/// Stage 3: device, pipelines, resource pool, backdrop manager, mask + composite.
/// Stage 4+ will add refraction, Fresnel, dispersion, fluid, caustics.
final class LiquidGlassRenderer: GlassRenderer {
    let rendererType: GlassRendererType = .liquid
    private(set) var isReady = false
    private var lastError: Error?
    private var lastConfig: GlassConfiguration?

    /// True when LiquidGlassEngine.shared initialised successfully on this machine.
    var engineAvailable: Bool { LiquidGlassEngine.shared != nil }

    func prepare(configuration: GlassConfiguration, environment: GlassRenderEnvironment) throws {
        guard let engine = LiquidGlassEngine.shared else {
            let err = GlassRendererError.deviceUnavailable
            lastError = err
            isReady = false
            throw err
        }
        guard engine.capabilities.canRunLiquid else {
            let err = GlassRendererError.unsupportedConfiguration(
                "Metal device does not meet Liquid Engine minimum requirements.")
            lastError = err
            isReady = false
            throw err
        }
        // Acquire a surface so subsequent frames have resources ready.
        // Actual texture allocation happens lazily on first render.
        let id = environment.surfaceID ?? UUID()
        _ = engine.acquireSurface(id: id)
        lastConfig = configuration
        lastError = nil
        isReady = true
    }

    func update(configuration: GlassConfiguration) {
        lastConfig = configuration
    }

    func releaseResources() {
        if let engine = LiquidGlassEngine.shared {
            engine.releaseAllSurfaces()
        }
        lastConfig = nil
        isReady = false
        lastError = nil
    }

    var lastFailureReason: String? { lastError?.localizedDescription }

    var capabilities: LiquidGlassCapabilities? {
        LiquidGlassEngine.shared?.capabilities
    }
}

// MARK: - Errors

enum GlassRendererError: LocalizedError {
    case notImplemented(String)
    case deviceUnavailable
    case shaderCompilationFailed(String)
    case allocationFailed
    case unsupportedConfiguration(String)

    var errorDescription: String? {
        switch self {
        case .notImplemented(let m): return m
        case .deviceUnavailable: return "No suitable Metal device available for Liquid Engine."
        case .shaderCompilationFailed(let m): return "Shader compilation failed: \(m)"
        case .allocationFailed: return "Failed to allocate GPU resources for glass rendering."
        case .unsupportedConfiguration(let m): return "Unsupported glass configuration: \(m)"
        }
    }
}

// MARK: - Central manager

/// Owns the active backends, resolves preferences, handles fallback and live switching.
/// Single instance; every glass surface consults it.
final class GlassRendererManager: ObservableObject {
    static let shared = GlassRendererManager()

    private let system = SystemGlassRenderer()
    private let liquid = LiquidGlassRenderer()

    /// Currently preferred global renderer (mirrors SettingsStore.glass.renderer after apply).
    @Published private(set) var activeType: GlassRendererType = .system

    /// Last error that caused a fallback (shown in diagnostics / settings).
    @Published private(set) var lastFallbackReason: String?

    /// Whether the Liquid Engine is currently usable on this machine.
    @Published private(set) var liquidSupported: Bool = false

    private var cancellables = Set<AnyCancellable>()

    private init() {
        // Probe the real Liquid Engine (Metal init + shader compile).
        if let engine = LiquidGlassEngine.shared, engine.capabilities.canRunLiquid {
            liquidSupported = true
            // Prepare the liquid backend with a minimal config so isReady becomes true.
            let cfg = GlassConfiguration(
                material: GlassConfig.preset(.frosted),
                renderer: .liquid,
                quality: .high,
                settings: SettingsStore.shared.glass
            )
            try? liquid.prepare(configuration: cfg, environment: GlassRenderEnvironment())
        } else {
            liquidSupported = false
        }

        // Observe settings changes so we can react to global renderer switches.
        SettingsStore.shared.$glass
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newSettings in
                self?.applyGlobalSettings(newSettings)
            }
            .store(in: &cancellables)
    }

    // MARK: Capability

    /// Best backend given a preference and current hardware / implementation state.
    func bestAvailable(preferring preferred: GlassRendererType) -> GlassRendererType {
        switch preferred {
        case .none:
            return .none
        case .system:
            return .system
        case .liquid:
            if liquidSupported && liquid.isReady { return .liquid }
            return .system
        case .automatic:
            if liquidSupported && liquid.isReady { return .liquid }
            return .system
        }
    }

    // MARK: Resolution (central – do not duplicate in scene nodes)

    /// Resolve the effective configuration for a surface.
    /// Precedence (as specified):
    /// 1. Global glass enabled
    /// 2. Per-mod / material “on” state
    /// 3. Per-mod renderer preference
    /// 4. Global renderer
    /// 5. Hardware / implementation capability
    /// 6. Fallback
    func resolve(
        material: GlassConfig?,
        preference: GlassRendererPreference = .inherit,
        global: GlassSettings? = nil
    ) -> GlassConfiguration? {
        let g = global ?? SettingsStore.shared.glass
        return GlassConfiguration.resolved(material: material, preference: preference, global: g)
    }

    // MARK: Lifecycle

    func applyGlobalSettings(_ settings: GlassSettings) {
        let desired = settings.renderer == .automatic
            ? bestAvailable(preferring: .automatic)
            : settings.renderer

        guard desired != activeType else { return }

        // Attempt to prepare the new backend.
        let env = GlassRenderEnvironment()
        let config = GlassConfiguration(
            material: GlassConfig.preset(.frosted),
            renderer: desired,
            quality: settings.quality,
            settings: settings
        )

        do {
            try prepare(type: desired, configuration: config, environment: env)
            activeType = desired
            lastFallbackReason = nil
        } catch {
            // Keep previous backend; record reason.
            lastFallbackReason = error.localizedDescription
            if settings.enableAutomaticFallback && desired == .liquid {
                // Soft-fallback to system.
                activeType = .system
                try? system.prepare(configuration: config, environment: env)
            }
        }
    }

    func prepare(type: GlassRendererType, configuration: GlassConfiguration, environment: GlassRenderEnvironment) throws {
        switch type {
        case .system, .automatic, .none:
            try system.prepare(configuration: configuration, environment: environment)
        case .liquid:
            try liquid.prepare(configuration: configuration, environment: environment)
        }
    }

    func update(configuration: GlassConfiguration) {
        switch configuration.renderer {
        case .system, .automatic, .none:
            system.update(configuration: configuration)
        case .liquid:
            liquid.update(configuration: configuration)
        }
    }

    func releaseAll() {
        system.releaseResources()
        liquid.releaseResources()
    }

    // MARK: Diagnostics helpers

    var systemReady: Bool { system.isReady }
    var liquidReady: Bool { liquid.isReady }
    var liquidFailureReason: String? { liquid.lastFailureReason }
}

// MARK: - Convenience for existing call sites

extension GlassConfig {
    /// Resolve using the central manager and current global settings.
    /// Existing code that only has a GlassConfig can call this.
    func resolvedConfiguration(
        preference: GlassRendererPreference = .inherit
    ) -> GlassConfiguration? {
        GlassRendererManager.shared.resolve(material: self, preference: preference)
    }
}
