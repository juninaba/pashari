import AppKit

final class RecordingPlayerController {
    var onFinish: ((Recording) -> Void)?

    private let storage: CaptureStorage
    private var players: [RecordingPlayerWindowController] = []

    init(storage: CaptureStorage) {
        self.storage = storage
    }

    var hasOpenPlayers: Bool { !players.isEmpty }

    func open(_ recording: Recording) {
        let player = RecordingPlayerWindowController(recording: recording, storage: storage)
        keep(player)
        player.show()
    }

    func keep(_ player: RecordingPlayerWindowController) {
        player.onClose = { [weak self, weak player] result in
            if let result {
                self?.onFinish?(result)
            }
            DispatchQueue.main.async {
                self?.players.removeAll { $0 === player }
            }
        }
        players.append(player)
    }

    func showPlayers() {
        for player in players where player.window.delegate != nil {
            player.window.makeKeyAndOrderFront(nil)
        }
    }
}
