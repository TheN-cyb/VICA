# VICA — iOS Müzik Çalar ve YouTube Ses İndirici

iOS 15.0+ (iPhone 6s / 7 / SE dahil iOS 15.8.8 uyumlu) için hafif, pil dostu, çevrimdışı müzik çalar ve dahili YouTube ses indirici.

## Özellikler
- **Yerel Müzik Desteği:** MP3, M4A, AAC, WAV, FLAC, ALAC, AIFF, CAF dosyalarını Dosyalar uygulamasından, klasörlerden, iTunes/Finder Dosya Paylaşımı'ndan veya Paylaş menüsünden ekleme.
- **Dahili YouTube Tarayıcı ve Otomatik İndirme:** YouTube / YouTube Music içinde gezin, tek tuşla ya da **Oto İndir** moduyla ses olarak indir ve seçtiğin çalma listesine otomatik ekle.
- **Doğrudan Ses Linki & Toplu İndirme:** Birden fazla YouTube linkini veya doğrudan `.mp3/.m4a/.wav/.flac` bağlantılarını topluca indir.
- **Az İnternet Harcayan Tasarım:** İndirme kalitesi seçimi (Veri Tasarrufu / Dengeli / Yüksek), Sadece Wi-Fi'de İndir seçeneği ve YouTube'da otomatik video oynatmayı engelleyen Veri Tasarrufu Modu.
- **8D Ses + Gerçek Reverb + 10 Bant Ekolayzer:** Kulaklıklar için yumuşak 360° 8D ses efekti, Slowed+Reverb / Nightcore, 10 bant ekolayzer, stereo sol/sağ denge ve A-B tekrar.
- **Kulaklık ve Arka Plan Desteği:** Ekran kapalıyken ve arka planda kesintisiz çalma, Kilit Ekranı ve Kontrol Merkezi kontrolleri, AirPods/Bluetooth/Kablolu kulaklık algılama ve kulaklık çıkınca otomatik duraklatma.
- **Pil ve RAM Optimizasyonu:** Duraklatıldığında ses motorunu uykuya alır, arka planda gereksiz arayüz zamanlayıcısını durdurur, YouTube tarayıcısını yalnızca sekme açıldığında yükler.

## GitHub Actions ile `.ipa` Derleme ve Sideloadly Kurulumu
1. Bu klasördeki tüm dosyaları (`.github`, `project.yml`, `VICA/`) yeni bir GitHub reposuna yükle.
2. GitHub'da **Actions** sekmesini aç. **Build VICA IPA** iş akışı otomatik çalışacaktır (çalışmazsa **Run workflow** butonuna bas).
3. Derleme bitince en alttaki **Artifacts** bölümünden `VICA-unsigned-ipa` arşivini indir ve içindeki `VICA.ipa` dosyasını çıkar.
4. Bilgisayarda **Sideloadly** uygulamasını aç, iPhone'unu bağla, `VICA.ipa` dosyasını sürükleyip Apple ID'n ile kur.
5. iPhone'da **Ayarlar → Genel → VPN ve Aygıt Yönetimi** bölümünden geliştirici profiline güven ver.
