import UIKit
import CarPlay
import Combine

/// Native iOS 15.0+ Apple CarPlay Audio scene delegate sharing `LibraryStore.shared` and `AudioPlayer.shared`
/// so locked-iPhone cold launches from a vehicle head unit immediately load the full music library.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPNowPlayingTemplateObserver {
    private var interfaceController: CPInterfaceController?
    private var cancellables = Set<AnyCancellable>()

    private var songsTabTemplate: CPListTemplate?
    private var favoritesTabTemplate: CPListTemplate?
    private var playlistsTabTemplate: CPListTemplate?
    private var activePlaylistDetailID: UUID?
    private weak var activePlaylistDetailTemplate: CPListTemplate?

    private let library = LibraryStore.shared
    private let player = AudioPlayer.shared

    // MARK: - CPTemplateApplicationSceneDelegate

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController

        // Ensure library documents are freshly scanned even when iPhone is locked in pocket (headless launch)
        library.scanDocuments(silent: true)

        configureNowPlayingTemplate()
        setupRootTabBar(on: interfaceController)
        bindLiveUpdates()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        CPNowPlayingTemplate.shared.remove(self)
        cancellables.removeAll()
        songsTabTemplate = nil
        favoritesTabTemplate = nil
        playlistsTabTemplate = nil
        activePlaylistDetailTemplate = nil
        activePlaylistDetailID = nil
        if self.interfaceController === interfaceController {
            self.interfaceController = nil
        }
    }

    // MARK: - Root CPTabBarTemplate (Şarkılar • Favoriler • Çalma Listeleri)

    private func setupRootTabBar(on ic: CPInterfaceController) {
        let songsTemplate = CPListTemplate(
            title: "Şarkılar",
            sections: buildSongListSections(songs: library.songs, emptyTitle: "Kütüphanede şarkı yok")
        )
        songsTemplate.tabTitle = "Şarkılar"
        songsTemplate.tabImage = UIImage(systemName: "music.note")

        let favoritesTemplate = CPListTemplate(
            title: "Favoriler",
            sections: buildSongListSections(songs: library.favorites, emptyTitle: "Henüz favori şarkı yok")
        )
        favoritesTemplate.tabTitle = "Favoriler"
        favoritesTemplate.tabImage = UIImage(systemName: "heart.fill")

        let playlistsTemplate = CPListTemplate(
            title: "Listeler",
            sections: buildPlaylistsSections()
        )
        playlistsTemplate.tabTitle = "Listeler"
        playlistsTemplate.tabImage = UIImage(systemName: "music.note.list")

        songsTabTemplate = songsTemplate
        favoritesTabTemplate = favoritesTemplate
        playlistsTabTemplate = playlistsTemplate

        let tabBar = CPTabBarTemplate(templates: [songsTemplate, favoritesTemplate, playlistsTemplate])
        ic.setRootTemplate(tabBar, animated: false, completion: nil)
    }

    // MARK: - Live Combine Sync (Library & Active Track Indicator)

    private func bindLiveUpdates() {
        cancellables.removeAll()

        library.objectWillChange
            .receive(on: DispatchQueue.main)
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshAllTemplates()
                self?.refreshNowPlayingButtons()
            }
            .store(in: &cancellables)

        player.objectWillChange
            .receive(on: DispatchQueue.main)
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.refreshAllTemplates()
                self.refreshNowPlayingButtons()
            }
            .store(in: &cancellables)
    }

    private func refreshAllTemplates() {
        songsTabTemplate?.updateSections(
            buildSongListSections(songs: library.songs, emptyTitle: "Kütüphanede şarkı yok")
        )
        favoritesTabTemplate?.updateSections(
            buildSongListSections(songs: library.favorites, emptyTitle: "Henüz favori şarkı yok")
        )
        refreshPlaylistsTemplates()
    }

    private func refreshPlaylistsTemplates() {
        playlistsTabTemplate?.updateSections(buildPlaylistsSections())
        if let pid = activePlaylistDetailID,
           let detailTemplate = activePlaylistDetailTemplate,
           let pl = library.playlist(id: pid) {
            let tracks = library.songs(for: pl)
            detailTemplate.updateSections(
                buildSongListSections(songs: tracks, emptyTitle: "Bu listede henüz şarkı yok")
            )
        }
    }

    // MARK: - Section & Item Builders (Respecting Head-Unit CPListTemplate.maximumItemCount)

    private func maxAllowedTrackRows() -> Int {
        let cap = Int(CPListTemplate.maximumItemCount)
        if cap > 4 {
            return min(cap - 3, 250)
        }
        return 100
    }

    private func buildSongListSections(songs: [Song], emptyTitle: String) -> [CPListSection] {
        guard !songs.isEmpty else {
            let emptyItem = CPListItem(
                text: emptyTitle,
                detailText: "iPhone'da VICA üzerinden müzik veya liste ekleyebilirsin.",
                image: UIImage(systemName: "music.quarternote.3")
            )
            emptyItem.handler = { _, completion in completion() }
            return [CPListSection(items: [emptyItem])]
        }

        // Top Quick-Action Section (Play All & Shuffle All — works for libraries of any size!)
        let playAllItem = CPListItem(
            text: "Tümünü Sırayla Çal",
            detailText: "\(songs.count) şarkı",
            image: UIImage(systemName: "play.circle.fill")
        )
        playAllItem.handler = { [weak self] _, completion in
            guard let self = self else { completion(); return }
            if self.player.shuffleEnabled {
                self.player.toggleShuffle()
            }
            self.player.play(songs: songs, startAt: 0)
            completion()
            self.presentNowPlayingIfNeeded()
        }

        let shuffleItem = CPListItem(
            text: "Karışık Çal",
            detailText: "\(songs.count) şarkıyı karıştır",
            image: UIImage(systemName: "shuffle.circle.fill")
        )
        shuffleItem.handler = { [weak self] _, completion in
            guard let self = self else { completion(); return }
            self.player.shufflePlay(songs)
            completion()
            self.presentNowPlayingIfNeeded()
        }

        let actionsSection = CPListSection(items: [playAllItem, shuffleItem])

        // Track Rows Section
        let limit = maxAllowedTrackRows()
        let visibleSongs = Array(songs.prefix(limit))
        let currentID = player.currentSong?.id

        let trackItems: [CPListItem] = visibleSongs.map { song in
            let subtitle = "\(song.artist) • \(Formatters.time(song.duration))"
            let art = carPlayArtwork(for: song.artworkFile)
            let item = CPListItem(text: song.title, detailText: subtitle, image: art)
            item.isPlaying = (currentID == song.id)
            item.playingIndicatorLocation = .trailing
            item.handler = { [weak self] _, completion in
                guard let self = self else { completion(); return }
                self.player.play(song: song, in: songs)
                completion()
                self.presentNowPlayingIfNeeded()
            }
            return item
        }

        let headerTitle = songs.count > visibleSongs.count
            ? "Şarkılar (İlk \(visibleSongs.count) / \(songs.count))"
            : "Şarkılar (\(songs.count))"
        let tracksSection = CPListSection(items: trackItems, header: headerTitle, sectionIndexTitle: nil)
        return [actionsSection, tracksSection]
    }

    private func buildPlaylistsSections() -> [CPListSection] {
        let playlists = library.playlists
        guard !playlists.isEmpty else {
            let emptyItem = CPListItem(
                text: "Çalma listesi bulunamadı",
                detailText: "VICA uygulamasından yeni çalma listesi oluşturabilirsin.",
                image: UIImage(systemName: "music.note.list")
            )
            emptyItem.handler = { _, completion in completion() }
            return [CPListSection(items: [emptyItem])]
        }

        let maxRows = max(20, Int(CPListTemplate.maximumItemCount) - 2)
        let items: [CPListItem] = playlists.prefix(maxRows).map { playlist in
            let tracks = library.songs(for: playlist)
            let totalSec = tracks.reduce(0.0) { $0 + $1.duration }
            let detail = "\(tracks.count) şarkı • \(Formatters.longDuration(totalSec))"
            let coverFile = playlist.artworkFile ?? tracks.first(where: { $0.artworkFile != nil })?.artworkFile
            let art = carPlayArtwork(for: coverFile, fallbackSymbol: "music.note.list")

            let item = CPListItem(text: playlist.name, detailText: detail, image: art)
            item.accessoryType = .disclosureIndicator
            item.handler = { [weak self] _, completion in
                guard let self = self else { completion(); return }
                completion()
                self.pushPlaylistDetail(playlist)
            }
            return item
        }

        return [CPListSection(items: items, header: "Çalma Listeleri (\(playlists.count))", sectionIndexTitle: nil)]
    }

    private func pushPlaylistDetail(_ playlist: Playlist) {
        guard let ic = interfaceController else { return }
        let tracks = library.songs(for: playlist)
        let detailTemplate = CPListTemplate(
            title: playlist.name,
            sections: buildSongListSections(songs: tracks, emptyTitle: "Bu listede henüz şarkı yok")
        )
        activePlaylistDetailID = playlist.id
        activePlaylistDetailTemplate = detailTemplate
        ic.pushTemplate(detailTemplate, animated: true, completion: nil)
    }

    // MARK: - CPNowPlayingTemplate & Dashboard Controls

    private func configureNowPlayingTemplate() {
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.isUpNextButtonEnabled = true
        nowPlaying.upNextTitle = "Sıradakiler"
        nowPlaying.isAlbumArtistButtonEnabled = false
        nowPlaying.add(self)
        refreshNowPlayingButtons()
    }

    private func refreshNowPlayingButtons() {
        var buttons: [CPNowPlayingButton] = []

        let shuffleBtn = CPNowPlayingShuffleButton { [weak self] _ in
            self?.player.toggleShuffle()
        }
        buttons.append(shuffleBtn)

        let repeatBtn = CPNowPlayingRepeatButton { [weak self] _ in
            self?.player.cycleRepeat()
        }
        buttons.append(repeatBtn)

        let isFav = player.currentSong?.isFavorite ?? false
        if let favImage = UIImage(systemName: isFav ? "heart.fill" : "heart") {
            let favBtn = CPNowPlayingImageButton(image: favImage) { [weak self] _ in
                guard let self = self, let song = self.player.currentSong else { return }
                self.library.toggleFavorite(song.id)
                self.refreshNowPlayingButtons()
            }
            buttons.append(favBtn)
        }

        let spatialIconName = player.cinemaModeEnabled ? "film.fill" : (player.isEightDEffectivelyActive ? "headphones.circle.fill" : "waveform")
        if let modeImage = UIImage(systemName: spatialIconName) {
            let modeBtn = CPNowPlayingImageButton(image: modeImage) { [weak self] _ in
                guard let self = self else { return }
                switch self.player.activeListeningProfile {
                case .musicHiFi:
                    self.player.applyListeningProfile(.cinema)
                case .cinema, .nightCinema:
                    self.player.applyListeningProfile(.deep8D)
                default:
                    self.player.applyListeningProfile(.musicHiFi)
                }
                self.refreshNowPlayingButtons()
            }
            buttons.append(modeBtn)
        }

        CPNowPlayingTemplate.shared.updateNowPlayingButtons(buttons)
    }

    private func presentNowPlayingIfNeeded() {
        guard let ic = interfaceController else { return }
        if ic.topTemplate === CPNowPlayingTemplate.shared {
            return
        }
        if !ic.templates.contains(where: { $0 === CPNowPlayingTemplate.shared }) {
            ic.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
        }
    }

    // MARK: - CPNowPlayingTemplateObserver (Up Next Queue on Car Display)

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        guard let ic = interfaceController else { return }
        let upcoming = player.upNext
        let items: [CPListItem]
        if upcoming.isEmpty {
            let empty = CPListItem(
                text: "Sırada başka şarkı yok",
                detailText: player.autoplayEnabled ? "Şarkı bitince Otomatik Çalma devam edecek." : nil,
                image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")
            )
            empty.handler = { _, completion in completion() }
            items = [empty]
        } else {
            let limit = maxAllowedTrackRows()
            items = Array(upcoming.prefix(limit).enumerated()).map { offset, song in
                let row = CPListItem(
                    text: song.title,
                    detailText: "\(song.artist) • \(Formatters.time(song.duration))",
                    image: carPlayArtwork(for: song.artworkFile)
                )
                row.handler = { [weak self] _, completion in
                    guard let self = self else { completion(); return }
                    self.player.jumpToUpNext(offset: offset)
                    completion()
                    ic.popTemplate(animated: true, completion: nil)
                }
                return row
            }
        }
        let queueTemplate = CPListTemplate(
            title: "Sıradakiler",
            sections: [CPListSection(items: items)]
        )
        if ic.templates.count < 5 {
            ic.pushTemplate(queueTemplate, animated: true, completion: nil)
        }
    }

    // MARK: - CarPlay Thumbnail Helper

    private func carPlayArtwork(for fileName: String?, fallbackSymbol: String = "music.note") -> UIImage? {
        if let image = ArtworkCache.shared.image(for: fileName) {
            return image.resized(maxSide: 96)
        }
        return UIImage(systemName: fallbackSymbol)
    }
}
