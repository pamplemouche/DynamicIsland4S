import SwiftUI

struct ContentView: View {
    @ObservedObject var model: PeninsulaModel
    @State private var geometry = NotchGeometry.current()
    @State private var pipOn = false
    @State private var liveActivityOn = false

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [.indigo, .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    Spacer(minLength: geometry.expandedSize.height + 26)

                    Text("DynamicPeninsula26")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                    Text(geometryDescription)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)

                    controls
                    settings
                    honestyBox
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }

            // The peninsula, flush with the top edge, growing out of
            // the hardware cutout.
            PeninsulaView(geometry: geometry,
                          event: model.event,
                          isExpanded: model.isExpanded) {
                model.toggleManual()
            }
            .ignoresSafeArea(edges: .top)
        }
        .onAppear {
            geometry = NotchGeometry.current()
        }
    }

    private var geometryDescription: String {
        switch geometry.kind {
        case .dynamicIsland:
            return "Dynamic Island détectée (\(Int(geometry.cutoutWidth))×\(Int(geometry.cutoutHeight)) pt) — la pilule épouse l'île."
        case .notch:
            return "Encoche détectée (\(Int(geometry.cutoutWidth))×\(Int(geometry.cutoutHeight)) pt) — au repos, la pilule est cachée derrière ; elle en sort comme un prolongement."
        case .none:
            return "Aucune encoche détectée — la pilule flotte en mini-bulle."
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Button {
                pipOn.toggle()
                if pipOn {
                    PiPOverlay.shared.start(geometry: geometry)
                    PiPOverlay.shared.update(event: model.event,
                                             expanded: model.isExpanded)
                } else {
                    PiPOverlay.shared.stop()
                }
            } label: {
                Label(pipOn ? "Arrêter l'overlay PiP" : "Lancer l'overlay PiP",
                      systemImage: "pip.enter")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button {
                liveActivityOn.toggle()
                if liveActivityOn {
                    LiveActivityManager.shared.start(
                        event: model.event,
                        batteryPercent: model.monitor.batteryPercent)
                } else {
                    LiveActivityManager.shared.stop()
                }
            } label: {
                Label(liveActivityOn ? "Arrêter la Live Activity"
                                     : "Lancer la Live Activity",
                      systemImage: "bolt.horizontal.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            HStack(spacing: 10) {
                Button("Charge") {
                    model.present(.charging(percent: model.monitor.batteryPercent),
                                  duration: 3)
                }
                Button("Minuteur 5 min") {
                    model.startTimer(minutes: 5)
                }
                Button("Musique") {
                    if let title = model.monitor.musicTitle {
                        model.present(.music(title: title,
                                             artist: model.monitor.musicArtist,
                                             playing: model.monitor.isMusicPlaying),
                                      duration: 5)
                    } else {
                        model.present(.custom(title: "Aucune musique",
                                              subtitle: "Lance un titre puis réessaie",
                                              symbol: "music.note"),
                                      duration: 3)
                    }
                }
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Réglages")
                .font(.headline)
                .foregroundStyle(.white)
            Toggle("Afficher la charge", isOn: $model.showCharging)
            Toggle("Afficher la musique", isOn: $model.showMusic)
            Toggle("Afficher les appels", isOn: $model.showCalls)
            Toggle("Afficher l'enregistrement d'écran", isOn: $model.showRecording)
            HStack {
                Text("Rétraction auto")
                Spacer()
                Text("\(Int(model.autoRetractSeconds)) s")
                    .foregroundStyle(.secondary)
            }
            Slider(value: $model.autoRetractSeconds, in: 2...10, step: 1)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
    }

    private var honestyBox: some View {
        Text("Sans jailbreak, iOS ne permet pas de clouer une fenêtre PiP : "
             + "l'utilisateur peut toujours la déplacer. On verrouille donc tout "
             + "le reste — lecture linéaire sans contrôles, ratio d'image figé sur "
             + "la pilule, re-rendu instantané au redimensionnement, tap qui rouvre "
             + "l'app — et la géométrie épouse l'encoche pour que le repos soit invisible.")
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.55))
    }
}
