import SwiftUI

struct ContentView: View {
    @StateObject private var audio = AudioRouter()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Micrófono\nizquierda → derecha")
                    .font(.system(size: 34, weight: .heavy))
                Text("Capta por el micrófono (canal izquierdo) y lo reproduce solo en un auricular.")
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    ear("I", "escucha", on: true)
                    Image(systemName: "arrow.right").font(.title).foregroundStyle(.red)
                    ear(audio.toRight ? "D" : "I", "habla", on: true)
                }

                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.2))
                        Capsule().fill(Color.red)
                            .frame(width: g.size.width * CGFloat(min(1, audio.level * 1.4)))
                            .animation(.linear(duration: 0.05), value: audio.level)
                    }
                }
                .frame(height: 14)

                Button(action: audio.toggle) {
                    Text(audio.running ? "Detener" : "Iniciar")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity, minHeight: 64)
                }
                .buttonStyle(.borderedProminent)
                .tint(audio.running ? Color.primary : Color.red)

                Text(audio.status).font(.footnote).foregroundStyle(.secondary)

                VStack(alignment: .leading) {
                    HStack {
                        Text("Volumen").bold()
                        Spacer()
                        Text(String(format: "%.1f×", audio.gain)).foregroundStyle(.secondary)
                    }
                    Slider(value: $audio.gain, in: 0...6, step: 0.1).tint(.red)
                }

                Picker("Salida", selection: $audio.toRight) {
                    Text("Auricular derecho").tag(true)
                    Text("Auricular izquierdo").tag(false)
                }
                .pickerStyle(.segmented)

                Text("**Usa audífonos.** Con el altavoz se produce acople. Sigue sonando con la pantalla bloqueada o en otras apps; verás el punto naranja del micrófono. Se pausa en llamadas y vuelve solo al colgar.")
                    .font(.callout)
                    .padding()
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(20)
        }
    }

    private func ear(_ letter: String, _ label: String, on: Bool) -> some View {
        VStack {
            Text(letter).font(.system(size: 44, weight: .bold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(on ? Color.red : .secondary.opacity(0.3), lineWidth: 3))
    }
}
