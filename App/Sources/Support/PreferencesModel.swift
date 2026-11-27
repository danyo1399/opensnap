import Combine
import OpenSnapCore

/// Observable wrapper around `PreferencesStore`; every change is saved immediately.
@MainActor
final class PreferencesModel: ObservableObject {
    @Published var value: Preferences {
        didSet { store.save(value) }
    }

    private let store: PreferencesStore

    init(store: PreferencesStore = PreferencesStore()) {
        self.store = store
        self.value = store.load()
    }

    func resetToDefaults() {
        value = Preferences()
    }
}
