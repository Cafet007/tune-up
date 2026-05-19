import SwiftUI
import Shared

struct ContentView: View {
    private let sharedMessage = SharedGreeting().message()
    private let phase = SharedBuildInfo.shared.phase()

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "music.note.list")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.tint)

            Text("Metrolist")
                .font(.largeTitle.bold())

            Text(sharedMessage)
                .font(.headline)
                .foregroundStyle(.secondary)

            Text("\(phase) iOS/KMP scaffold is running.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
