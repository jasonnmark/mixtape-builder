import Foundation
import MusicKit

/// Creates the library playlist inside the user's chosen folder (or at root).
struct PlaylistWriter {
    static var folderName: String { AppSettings.folderName }

    struct Written { let name: String; let id: String?; let folder: String? }

    @concurrent func write(name: String, description: String, songs: [Song]) async -> Written {
        // Snapshot once; the Setup picker may change it mid-build.
        let folder = Self.folderName
        if !folder.isEmpty,
           let folderID = await ensureFolder(named: folder),
           case .created(let id) = await createViaAPI(name: name, description: description, songs: songs, folder: folder, folderID: folderID) {
            return Written(name: name, id: id, folder: folder)
        }
        // Root, or fallback when the folder path failed.
        do {
            let p = try await MusicLibrary.shared.createPlaylist(name: name, description: description, items: songs)
            log(folder.isEmpty ? "Created playlist at library root" : "Created playlist at library root (folder unavailable)")
            return Written(name: p.name, id: p.id.rawValue, folder: nil)
        } catch {
            log("Playlist creation failed: \(error.localizedDescription)")
            return Written(name: name, id: nil, folder: nil)
        }
    }

    // MARK: Folder

    struct FolderList: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable { let name: String? }
            let id: String; let type: String; let attributes: Attributes?
        }
        let data: [Item]
    }

    private static let rootChildren = "https://api.music.apple.com/v1/me/library/playlist-folders/p.playlistsroot/children?limit=100"

    /// Unique names of top-level playlist folders, for the Setup picker.
    @concurrent static func existingFolders() async -> [String] {
        guard let url = URL(string: rootChildren) else { return [] }
        do {
            let resp = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
            let list = try JSONDecoder().decode(FolderList.self, from: resp.data)
            let names = list.data.filter { $0.type == "library-playlist-folders" }.compactMap { $0.attributes?.name }
            return Array(Set(names)).sorted()
        } catch {
            log("Folder list failed: \(error.localizedDescription)")
            return []
        }
    }

    private func ensureFolder(named folder: String) async -> String? {
        // Trust the cached ID; a stale one fails the create and falls back.
        if let cached = AppSettings.cachedFolderID { return cached }
        if let found = await findFolder(named: folder) {
            cache(found, for: folder)
            return found
        }
        return await createFolder(named: folder)
    }

    /// Only cache if the setting still matches what we resolved.
    private func cache(_ id: String, for folder: String) {
        if AppSettings.folderName == folder { AppSettings.cachedFolderID = id }
    }

    private func findFolder(named folder: String) async -> String? {
        guard let url = URL(string: Self.rootChildren) else { return nil }
        do {
            let resp = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
            let list = try JSONDecoder().decode(FolderList.self, from: resp.data)
            return list.data.first { $0.type == "library-playlist-folders" && $0.attributes?.name == folder }?.id
        } catch {
            log("Folder lookup failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func createFolder(named folder: String) async -> String? {
        guard !folder.isEmpty, let url = URL(string: "https://api.music.apple.com/v1/me/library/playlist-folders") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["attributes": ["name": folder]])
        do {
            let resp = try await MusicDataRequest(urlRequest: req).response()
            let list = try JSONDecoder().decode(FolderList.self, from: resp.data)
            guard let id = list.data.first?.id else { return nil }
            cache(id, for: folder)
            log("Created folder '\(folder)'")
            return id
        } catch {
            log("Folder creation failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Playlist via REST (supports parent folder)

    enum CreateOutcome { case created(String?); case failed }

    private func createViaAPI(name: String, description: String, songs: [Song], folder: String, folderID: String) async -> CreateOutcome {
        guard let url = URL(string: "https://api.music.apple.com/v1/me/library/playlists") else { return .failed }
        let body: [String: Any] = [
            "attributes": ["name": name, "description": description],
            "relationships": [
                "tracks": ["data": songs.map { ["id": $0.id.rawValue, "type": "songs"] }],
                "parent": ["data": [["id": folderID, "type": "library-playlist-folders"]]]
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let resp = try await MusicDataRequest(urlRequest: req).response()
            // Request succeeded; an unparseable body must not trigger a duplicate.
            let id = (try? JSONDecoder().decode(FolderList.self, from: resp.data))?.data.first?.id
            log("Created '\(name)' in '\(folder)' (\(songs.count) songs)")
            return .created(id)
        } catch {
            log("API playlist creation failed: \(error.localizedDescription)")
            if AppSettings.folderName == folder { AppSettings.clearFolderCache() }
            return .failed
        }
    }
}
