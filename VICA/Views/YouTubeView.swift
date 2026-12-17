import SwiftUI

struct YouTubeView: View {
    @ObservedObject private var browser = YouTubeBrowserModel.shared
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var ui: UIState

    @State private var searchText = ""
    @State private var showLinkSheet = false
    @State private var pastedLink = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Top navigation & search bar
                HStack(spacing: 6) {
                    Button { browser.goBack() } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 26, height: 32)
                    }
                    .disabled(!browser.canGoBack)

                    Button { browser.goForward() } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 26, height: 32)
                    }
                    .disabled(!browser.canGoForward)

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("YouTube'da ara veya link", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .submitLabel(.search)
                            .onSubmit {
                                browser.search(searchText)
                                hideKeyboard()
                            }
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.16)))

                    // Quick Auto-Download toggle
                    Button {
                        downloads.autoDownloadFromBrowser.toggle()
                        Haptics.light()
                        library.showToast(downloads.autoDownloadFromBrowser
                                          ? "Oto İndir AÇIK: Açtığın şarkılar otomatik iner"
                                          : "Oto İndir kapalı")
                    } label: {
                        Image(systemName: downloads.autoDownloadFromBrowser ? "arrow.down.circle.fill" : "arrow.down.circle")
                            .font(.body.weight(.semibold))
                            .foregroundColor(downloads.autoDownloadFromBrowser ? .green : .secondary)
                            .frame(width: 28, height: 32)
                    }

                    Menu {
                        Button { browser.load(YouTubeBrowserModel.youtubeHome) } label: {
                            Label("YouTube Ana Sayfa", systemImage: "play.rectangle.fill")
                        }
                        Button { browser.load(YouTubeBrowserModel.musicHome) } label: {
                            Label("YouTube Music", systemImage: "music.note")
                        }
                        Button { browser.reload() } label: {
                            Label("Sayfayı Yenile", systemImage: "arrow.clockwise")
                        }
                        Divider()
                        Menu {
                            ForEach(AudioDownloadQuality.allCases) { q in
                                Button {
                                    downloads.quality = q
                                    library.showToast("İndirme kalitesi: \(q.rawValue)")
                                } label: {
                                    if downloads.quality == q {
                                        Label(q.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(q.rawValue)
                                    }
                                }
                            }
                        } label: {
                            Label("Ses Kalitesi: \(downloads.quality.shortLabel)", systemImage: "dial.min")
                        }
                        Divider()
                        Button {
                            pastedLink = UIPasteboard.general.string ?? ""
                            showLinkSheet = true
                        } label: {
                            Label("Linkten Direkt İndir", systemImage: "link.badge.plus")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 28, height: 32)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.bar)

                // Loading progress bar
                if browser.isLoading && browser.progress < 1 {
                    ProgressView(value: browser.progress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                }

                // WebView fills available space cleanly above download bar & mini player
                WebViewContainer(webView: browser.webView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { browser.loadInitialIfNeeded() }

                // Docked download bar (never overlaps MiniPlayer or YouTube bottom tabs)
                if let videoID = browser.currentVideoID {
                    downloadBanner(videoID: videoID)
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                        .padding(.bottom, player.currentSong != nil ? 4 : 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // MiniPlayer stacked directly below the download bar
                if player.currentSong != nil {
                    MiniPlayerView()
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32), value: browser.currentVideoID)
            .animation(.spring(response: 0.32), value: player.currentSong?.id)
            .navigationBarHidden(true)
            .sheet(isPresented: $showLinkSheet) {
                NameInputSheet(title: "Linkten İndir", placeholder: "YouTube veya MP3/M4A linki yapıştır", text: $pastedLink) { link in
                    let count = downloads.enqueueFromText(link)
                    if count > 0 {
                        ui.selectedTab = .downloads
                    } else {
                        library.showToast("Geçerli bir YouTube veya ses linki değil")
                    }
                }
                .themed()
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func downloadBanner(videoID: String) -> some View {
        let activeItem = downloads.item(for: videoID)
        let alreadyInLibrary = library.containsYouTube(videoID)

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(browser.pageTitle.isEmpty ? "Video hazır" : browser.pageTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if let item = activeItem, item.state.isActive {
                    Text(item.state == .downloading ? "İndiriliyor %\(Int(item.progress * 100))" : item.state.label)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                } else if alreadyInLibrary {
                    Text("Kütüphanende zaten var")
                        .font(.caption)
                        .foregroundColor(.green)
                } else {
                    Text("Ses (M4A) • \(downloads.quality.rawValue)")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                }
            }
            Spacer(minLength: 4)

            if let item = activeItem, item.state.isActive {
                ProgressView()
                    .tint(.white)
                    .padding(.trailing, 4)
            } else {
                Button {
                    downloads.download(videoID: videoID, pageTitle: browser.pageTitle.isEmpty ? nil : browser.pageTitle)
                } label: {
                    Label(alreadyInLibrary ? "Tekrar" : "İndir", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.accentColor))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.88))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.15)))
        )
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
