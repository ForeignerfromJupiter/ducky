import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            Tab("Devices", systemImage: "hifispeaker.2") {
                DevicesSettingsView(model: model)
            }
            Tab("Volume", systemImage: "slider.horizontal.3") {
                VolumeSettingsView(model: model)
            }
            Tab("Scenes", systemImage: "rectangle.stack") {
                ScenesSettingsView(model: model)
            }
            Tab("Auto-switch", systemImage: "arrow.triangle.swap") {
                AutoSwitchSettingsView(model: model)
            }
            Tab("General", systemImage: "gearshape") {
                GeneralSettingsView(model: model)
            }
        }
        .frame(width: 760, height: 540)
    }
}
