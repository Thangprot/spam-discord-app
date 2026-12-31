# QT Studio — Hệ Sinh Thái Ứng Dụng Discord Đa Nền Tảng (iOS • Android • Support • Rust Native • Cloudflare • Auto-Key Bot)

Kho mã nguồn tổng hợp toàn bộ hệ sinh thái **QT Studio** gồm ứng dụng người dùng trên **iOS** và **Android**, ứng dụng **Đội Ngũ Hỗ Trợ (QTSupport)**, thư viện xử lý âm thanh/video & mã hóa đầu-cuối **Rust Native (`DaveFFI` / `dave_jni`)**, máy chủ **Cloudflare Worker**, và **Bot bán License Key tự động**.

---

## Mục Lục

- [1. Kiến Trúc Tổng Thể](#1-kiến-trúc-tổng-thể)
- [2. Danh Sách Các Ứng Dụng & Thành Phần](#2-danh-sách-các-ứng-dụng--thành-phần)
  - [2.1. iOS Main App (`Discord.ipa`)](#21-ios-main-app-discordipa)
  - [2.2. iOS Support Team App (`QTSupport.ipa`)](#22-ios-support-team-app-qtsupportipa)
  - [2.3. Android App (`DiscordTool-Android.apk`)](#23-android-app-discordtool-androidapk)
  - [2.4. Lõi Native Rust (`DaveFFI` & `android/dave_jni`)](#24-lõi-native-rust-daveffi--androiddave_jni)
  - [2.5. Máy Chủ Cloudflare Worker (`file server cloudflare.txt`)](#25-máy-chủ-cloudflare-worker-file-server-cloudflaretxt)
  - [2.6. Bot Bán Key Tự Động (`bot_sell_key/`)](#26-bot-bán-key-tự-động-bot_sell_key)
- [3. Cơ Chế Hoạt Động Cốt Lõi](#3-cơ-chế-hoạt-động-cốt-lõi)
- [4. Cấu Trúc Thư Mục Dự Án](#4-cấu-trúc-thư-mục-dự-án)
- [5. Build & CI/CD (GitHub Actions + Triển Khai)](#5-build--cicd-github-actions--triển-khai)
- [6. Ghi Chú Bảo Mật & Vận Hành](#6-ghi-chú-bảo-mật--vận-hành)

---

## 1. Kiến Trúc Tổng Thể

```mermaid
flowchart TB
    subgraph Clients["Ứng Dụng Client"]
        IOS["iOS Main App<br/>(SwiftUI • Sources/Discord)"]
        SUP["iOS Support App<br/>(QTSupport • Sources/SupportApp)"]
        AND["Android App + Floating Overlay<br/>(Kotlin / Compose • android/)"]
    end

    subgraph Native["Lõi Xử Lý Media & E2EE (Rust)"]
        FFI["DaveFFI (libdave_ffi.a)<br/>DAVE MLS • Opus • WebRTC • XChaCha20"]
        JNI["dave_jni (libdave_jni.so)<br/>JNI Bridge dùng chung lõi DaveFFI"]
    end

    subgraph Backend["Máy Chủ & Tự Động Hóa"]
        CF["Cloudflare Worker<br/>(License • Remote Config • OTA • Support • Quest)"]
        BOT["Bot Bán Key Tự Động<br/>(Python • VietQR • Autobank)"]
    end

    subgraph DiscordNet["Hạ Tầng Discord"]
        API["Discord REST API & Gateway WebSocket"]
        VOICE["Discord Voice Gateway v8 & Media UDP/WebRTC"]
    end

    IOS --> FFI
    AND --> JNI
    JNI --> FFI

    IOS <-->|"License / Feature Auth / OTA / Support"| CF
    AND <-->|"License / Feature Auth / OTA / Support"| CF
    SUP <-->|"Quản lý Ticket / Tra cứu & Cấp Key"| CF
    BOT <-->|"Tự động tạo & cấp License Key"| CF

    IOS <--> API
    IOS <--> VOICE
    AND <--> API
    AND <--> VOICE
```

---

## 2. Danh Sách Các Ứng Dụng & Thành Phần

| Thành phần | Nền tảng / Công nghệ | Thư mục / Tệp nguồn | Sản phẩm đầu ra |
| :--- | :--- | :--- | :--- |
| **iOS Main App** | SwiftUI, Swift 5, iOS 16+ | `Sources/Discord/` | `Discord.ipa` |
| **iOS Support App** | SwiftUI, Keychain AES-GCM, Vision QR | `Sources/SupportApp/` | `QTSupport.ipa` |
| **Android App** | Kotlin, Jetpack Compose, Material 3, API 26–35 | `android/` | `DiscordTool-Android.apk` |
| **Native Media Core** | Rust (`davey`, `ropus`, `str0m`, `chacha20poly1305`) | `DaveFFI/`, `android/dave_jni/` | `libdave_ffi.a`, `libdave_jni.so` |
| **Backend Server** | Cloudflare Workers (JavaScript) | `file server cloudflare.txt` | Cloudflare Worker API & Web Admin |
| **Auto-Sell Key Bot** | Python 3 (`aiohttp`, `asyncio`) | `bot_sell_key/` | Dịch vụ bán & cấp key 24/7 |

---

### 2.1. iOS Main App (`Discord.ipa`)

- **Bundle ID:** `com.quocthang.discord` • **Yêu cầu:** iOS 16.0 trở lên (tương thích iOS 16 / 17 / 18 / 26).
- **Cấu hình XcodeGen:** [`project.yml`](project.yml) + [`info.plist`](info.plist).

#### Các chức năng chính
1. **Quản lý Tài khoản (Tab Tokens)** — [`ModernViews.swift`](Sources/Discord/ModernViews.swift), [`app.swift`](Sources/Discord/app.swift)
   - Nhập tài khoản trực tiếp hoặc import hàng loạt từ tệp `.txt`.
   - Kiểm tra trạng thái `LIVE` / `DIE` theo nhịp an toàn, tự động chọn/bỏ chọn nhiều tài khoản, đồng bộ danh sách máy chủ chung.
   - Sử dụng **`DiscordTokenSessionPool`** ([`SecurityEngine.swift`](Sources/Discord/SecurityEngine.swift)): mỗi tài khoản có `URLSession` và `HTTPCookieStorage` nội bộ cô lập riêng (không trộn cookie giữa các tài khoản), đồng bộ thông tin trình duyệt Apple WebKit/Safari theo đúng phiên bản iOS của thiết bị.

2. **Nhắn Tin Tự Động (Tab 0)** — [`ModernViews.swift`](Sources/Discord/ModernViews.swift), [`app.swift`](Sources/Discord/app.swift)
   - Tải danh sách Server chung giữa các tài khoản đã chọn và phân nhóm kênh theo danh mục (Category).
   - Hỗ trợ soạn nhiều mẫu nội dung, tiền tố/hậu tố, tag thành viên, tùy chỉnh độ trễ gửi (`delay`), tạm dừng/tiếp tục, và chạy nền liên tục (`BackgroundManager` + `NowPlayingHelper` trên màn hình khóa).

3. **Voice Studio: Xả Nhạc, Nói Qua Mic & Treo Phòng 24/7** — [`app.swift`](Sources/Discord/app.swift), [`LiveMicAndDSP.swift`](Sources/Discord/LiveMicAndDSP.swift), [`VideoStreamEngine.swift`](Sources/Discord/VideoStreamEngine.swift)
   - **Chọn Server & Kênh Voice độc lập (`VoiceGuildPickerSheet`):** Mở nút *Chọn Kênh* ở cả **Xả Nhạc** và **Treo Room** sẽ tự động tải danh sách Server và kênh Voice/Stage ngay lập tức theo chế độ *1 Token* hoặc *Cả Dàn* mà không cần mở tab đầu tiên trước; khi dán trực tiếp Channel ID, Gateway tự trích xuất `guild_id` từ gói `READY`.
   - **Xả Nhạc & Nói Qua Mic (`MusicStreamManager` + `LiveMicAndDSP`):**
     - Hỗ trợ 3 chế độ nguồn âm thanh: **Chỉ Xả Nhạc**, **Chỉ Nói Qua Mic**, và **Nhạc + Mic (MC)** kèm **Auto-Duck** (tự hạ nhỏ nhạc nền khi nói).
     - Bộ xử lý DSP thời gian thực: lọc thông cao (High-pass), tăng âm theo thang dB chuẩn, hiệu ứng âm thanh (Bass, Nightcore, Slowed, Echo, Voice Changer), phát danh sách nhạc theo thứ tự/lặp/ngẫu nhiên và tua thanh thời gian.
     - Mã hóa Opus 48kHz stereo qua `DaveFFI` và truyền trực tiếp vào kênh Voice Discord hỗ trợ DAVE E2EE.
   - **Treo Phòng Voice 24/7 (`VoiceRoomManager` + `VideoStreamEngine`):**
     - Kết nối 1 hoặc nhiều tài khoản vào phòng Voice, điều khiển trạng thái Mic/Loa/Camera, tự động nối lại an toàn theo độ trễ tăng dần (exponential backoff).
     - **Go Live Stream & Fake Cam chạy song song:** Hỗ trợ phát video/ảnh từ thư viện ảnh, tệp tin hoặc mẫu ảo; tự nhận diện Nitro (`1080p60 • 8Mbps`) và Free/Basic (`720p30 • 2.5Mbps`); có bộ đệm chuyển mã sẵn H.264 (`H264FullVideoCacheManager`) giúp phát nền tiêu thụ rất ít GPU.
     - Hỗ trợ bật song song **Live Mic** và **Trạng thái Game** ngay trong phiên treo phòng.

4. **Trạng Thái Game Tùy Chỉnh (Fake Game / Rich Presence)** — [`FakeGameEngine.swift`](Sources/Discord/FakeGameEngine.swift)
   - Chọn nhanh từ kho game mẫu tải động từ Cloudflare Worker hoặc tự tùy biến tên game, trạng thái, chi tiết, ảnh đại diện (tự động ký đường dẫn ảnh ngoài thành `mp:external/...`).
   - Hỗ trợ chạy độc lập nhiều tài khoản hoặc gắn trực tiếp vào phiên Xả Nhạc / Treo Room.

5. **Quản Trị Server (Bot & User Scope)** — [`ModernViews.swift`](Sources/Discord/ModernViews.swift), [`app.swift`](Sources/Discord/app.swift)
   - Hỗ trợ quản lý theo tài khoản Bot hoặc User (tùy phạm vi được mở trên License Key): liệt kê máy chủ theo quyền, quản lý kênh, vai trò, tên máy chủ và danh sách thành viên.

6. **Nhiệm Vụ Mời Bạn, Bảng Xếp Hạng Tuần & Giftcode** — [`InviteQuestEngine.swift`](Sources/Discord/InviteQuestEngine.swift)
   - Tạo đường dẫn mời Discord riêng cho từng thiết bị/tài khoản, theo dõi số lượt mời hợp lệ để nhận thêm thời gian sử dụng app, xem bảng xếp hạng tuần và nhập mã Giftcode trực tiếp trong ứng dụng.

7. **Hỗ Trợ Trực Tuyến, Trợ Lý AI & Cập Nhật Nóng (OTA)** — [`SupportChatEngine.swift`](Sources/Discord/SupportChatEngine.swift), [`ModernViews.swift`](Sources/Discord/ModernViews.swift)
   - Tra cứu chi tiết trạng thái License Key (thời hạn còn lại, số thiết bị, danh sách tính năng được cấp phép).
   - Mở phiếu hỗ trợ (ticket) nhắn tin trực tiếp với nhân viên Support (hỗ trợ gửi ảnh, trả lời trích dẫn, thả biểu cảm) hoặc hỏi đáp nhanh với Trợ lý AI.
   - Kiểm tra và áp dụng cập nhật nóng cấu hình (Live Update) hoặc cài đặt phiên bản IPA mới qua OTA.

---

### 2.2. iOS Support Team App (`QTSupport.ipa`)

- **Bundle ID:** `com.quocthang.support` • **Mã nguồn:** [`Sources/SupportApp/`](Sources/SupportApp/) + [`support_info.plist`](support_info.plist).
- Ứng dụng riêng biệt dành cho đội ngũ CSKH/Support vận hành trực tiếp trên iPhone/iPad:
  - **Đăng nhập bằng Support Key:** Hỗ trợ dán key hoặc quét mã QR qua camera (`AVFoundation` + `Vision`), lưu khóa mã hóa AES-256-GCM gắn phần cứng vào iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
  - **Tab Đơn Hỗ Trợ:** Lọc phiếu theo trạng thái (`Tất cả`, `Chờ nhận`, `Đang hỗ trợ`, `Đã đóng`), nhận xử lý đơn, nhắn tin thời gian thực với người dùng, gửi ảnh đính kèm, xem nhanh thông tin License Key của khách và đóng phiên hỗ trợ.
  - **Tab Check Key Khách:** Tra cứu tức thì trạng thái hoạt động, thời hạn, HWID và các tính năng của bất kỳ License Key nào.
  - **Tab Key Của Tôi:** Tạo mới và quản lý danh sách License Key (dành cho tài khoản Support được Admin cấp quyền).
  - **Tab Trực 24/7:** Theo dõi trạng thái trực tuyến và gửi thông báo cục bộ khi có đơn mới hoặc tin nhắn mới từ khách hàng.

---

### 2.3. Android App (`DiscordTool-Android.apk`)

- **Application ID:** `com.quocthang.discord` • **Yêu cầu:** Android 8.0 (API 26) đến Android 15 (API 35) • **ABI:** `arm64-v8a`, `armeabi-v7a`.
- **Mã nguồn:** [`android/`](android/) (Kotlin + Jetpack Compose Material 3 + OkHttp + Coroutines + Rust JNI).

#### Các điểm nổi bật & chức năng trên Android
1. **Menu Nổi Trên App Discord Chính Thức (`DiscordOverlayService` & `DiscordAppWatcherService`):**
   - Hoạt động trực tiếp trên ứng dụng Discord cài từ Google Play mà **không cần Root** và **không cần cài bản APK chỉnh sửa**.
   - Hiển thị bong bóng nổi `"QT"` có thể kéo thả bám cạnh màn hình; chạm để bung bảng điều khiển nhanh Voice Changer, Nhạc, Fake Cam và Fake Game ngay khi đang ở trong phòng Voice.
   - Tùy chọn dịch vụ `DiscordAppWatcherService` (`canRetrieveWindowContent="false"`, không đọc nội dung màn hình) để tự phát hiện khi người dùng mở hoặc thoát Discord và bật/ẩn bong bóng tự động.
2. **Quản lý Tài khoản (`AccountsTab`):** Hỗ trợ đăng nhập trực tiếp qua WebView tích hợp (`DiscordLoginSheet`), quét ảnh mã QR (`QrImageDecoder` sử dụng ZXing) hoặc dán token thủ công.
3. **Voice, Nhạc & Fake Cam (`VoiceCamTab`):** Tích hợp `AudioStreamEngine`, `VoiceDspProcessor` (Voice Changer, Stereo Ear Mode, tăng âm), `FakeCamVideoEngine` và `DiscordVoiceEngine` kết nối DAVE E2EE qua `DaveNative` (`libdave_jni.so`).
4. **Fake Game (`FakeGameTab`), Hỗ Trợ AI & Nhân Viên (`SupportTab`), Invite Quest (`InviteQuestDialog`) và Thông Tin / OTA (`InfoOtaTab`):** Đồng bộ đầy đủ cơ chế License Key, Remote Config và bảo mật nhiều lớp với bản iOS.

---

### 2.4. Lõi Native Rust (`DaveFFI` & `android/dave_jni`)

- **Thư mục:** [`DaveFFI/`](DaveFFI/) (dùng cho iOS & làm crate lõi) và [`android/dave_jni/`](android/dave_jni/) (lớp cầu nối JNI cho Android).
- **Thành phần chính:**
  - **`davey` (Discord DAVE E2EE / MLS):** Quản lý phiên mã hóa đầu-cuối (KeyPackage, External Sender, Proposals, Commit, Welcome, Transition) và mã hóa/giải mã khung media Opus & H.264.
  - **`ropus`:** Bộ mã hóa âm thanh Opus tốc độ cao trực tiếp từ mẫu PCM Float32 48kHz.
  - **`str0m` + `chacha20poly1305`:** Xử lý tầng truyền tải WebRTC (`webrtc_transport.rs`: SDP Offer/Answer, ICE/DTLS/SRTP cho video stream), chuẩn hóa header H.264 SPS VUI, và mã hóa khung vận chuyển `aead_xchacha20_poly1305_rtpsize`.
- **Cơ chế liên kết:**
  - **iOS:** Biên dịch thành thư viện tĩnh `DaveFFI/lib/libdave_ffi.a` (`aarch64-apple-ios`) và gọi từ Swift qua [`DaveFFI/include/dave_ffi.h`](DaveFFI/include/dave_ffi.h).
  - **Android:** Biên dịch bằng `cargo-ndk` thành `libdave_jni.so` (`arm64-v8a`, `armeabi-v7a`) và gọi từ Kotlin qua [`DaveNative.kt`](android/app/src/main/java/com/quocthang/discord/nativebridge/DaveNative.kt).

---

### 2.5. Máy Chủ Cloudflare Worker (`file server cloudflare.txt`)

- Máy chủ serverless chạy trên **Cloudflare Workers**, đóng vai trò trung tâm điều phối cho toàn bộ ứng dụng iOS, Android, Support App và Bot bán key:
  - **Cấp phép & Quản lý License Key:** Kích hoạt gắn HWID (`/activate`), kiểm tra định kỳ (`/validate`, `/config`), gia hạn, khóa/mở khóa, reset thiết bị và phân quyền chi tiết từng tính năng lẻ (`tokens`, `spam`, `voice`, `music`, `live_mic`, `fake_game`, `bot_nuke`, `user_nuke`, `support`).
  - **Remote Feature Config Vault (`/feature-auth`):** Cấp cấu hình API, route, header, tham số Voice/DSP và danh sách game mẫu theo từng scope chức năng ngay trong RAM (có thời hạn ngắn và gia hạn tự động), hạn chế lưu cứng cấu hình trong ứng dụng.
  - **Cập nhật nóng & Phân phối OTA:** Kiểm tra/áp dụng bản vá nóng cấu hình (`/app-update/check`, `/app-update/apply`), tải UI bundle động (`/ui-bundle`), tải lên từng mảnh file `.ipa` và cấp liên kết cài đặt OTA Apple (`/ota/manifest.plist`, `/ota/app.ipa`).
  - **Hệ thống CSKH & AI Chat:** Quản lý tài khoản nhân viên Support, phân quyền tạo key, hàng đợi ticket thời gian thực và tích hợp Trợ lý AI.
  - **Invite Quest, BXH Tuần & Giftcode:** Xác minh lời mời trên Discord, gửi mã kích hoạt, xếp hạng tuần và đổi mã Giftcode (`/quest/*`, `/giftcode/redeem`).
  - **Web Admin Dashboard:** Giao diện quản trị trực quan phục vụ theo dõi key, cảnh báo toàn vẹn, cấu hình OTA, quản lý đội Support và cài đặt hệ thống.

---

### 2.6. Bot Bán Key Tự Động (`bot_sell_key/`)

- **Mã nguồn:** [`bot_sell_key/bot_sell_key.py`](bot_sell_key/bot_sell_key.py), [`bot_sell_key/requirements.txt`](bot_sell_key/requirements.txt), [`bot_sell_key/chay_bot.bat`](bot_sell_key/chay_bot.bat).
- **Cách hoạt động:**
  1. Kết nối trực tiếp vào Discord Gateway v9 (nhận lệnh qua tag `@Bot <lệnh>` trong Server hoặc nhắn trực tiếp ở tin nhắn riêng DM).
  2. Khi khách tạo đơn mua Key Full hoặc thuê lẻ từng chức năng (`mua <thời_hạn> [chức_năng]`), bot tính giá (tự động chiết khấu cho tài khoản **Seller**), giới hạn tối đa 3 đơn / 10 phút để chống tạo đơn rác, rồi sinh mã **VietQR** động với số tiền và nội dung chuyển khoản riêng cho từng đơn.
  3. Vòng lặp nền quét lịch sử giao dịch ngân hàng định kỳ (6 giây/lần, kèm cửa sổ ân hạn giao dịch trễ 30 phút để tránh thất thoát tiền khi chuyển khoản sát giờ hết hạn).
  4. Ngay khi khớp giao dịch, bot gọi API Cloudflare Worker tạo License Key đúng gói & chức năng đã mua, rồi gửi thẳng Key vào hộp thư riêng (DM) của khách hàng.
- **Các lệnh phổ biến:**
  - Người dùng: `gia`, `mua <thời_hạn> [chức_năng]`, `kiemtra`, `laykey`, `huy <mã_đơn>`.
  - Quản trị viên: `setgia`, `setgiale`, `setgoi`, `xoagoi`, `setseller`, `unseller`, `listseller`, `setbank`, `setmaxdev`, `taokey`, `duyetdon`, `doanhthu`.

---

## 3. Cơ Chế Hoạt Động Cốt Lõi

1. **Khởi động & Xác thực License (Layer 1–5):**
   - Ứng dụng tạo mã định danh thiết bị (lưu an toàn trong iOS Keychain / Android Encrypted Preferences), kiểm tra toàn vẹn mã nguồn và gửi yêu cầu xác thực đã mã hóa AES-256-GCM lên Cloudflare Worker.
   - Sau khi xác thực thành công, máy chủ trả về danh sách tính năng được phép sử dụng (`allowed_features`) và nạp giao diện/cấu hình động vào bộ nhớ RAM.
2. **Ủy quyền theo chức năng (Scoped Feature Permit):**
   - Trước khi chạy từng tính năng (Tokens, Voice, Music, Live Mic, Fake Game, Support...), ứng dụng gọi `/feature-auth` cho đúng scope đó để nhận bộ đường dẫn, thông số DSP và cấu hình phiên ngắn hạn.
3. **Cô lập phiên mạng theo từng tài khoản:**
   - Trên iOS, `DiscordTokenSessionPool` cấp cho mỗi tài khoản một `URLSession` và `HTTPCookieStorage` nội bộ riêng biệt, tái sử dụng xuyên suốt các yêu cầu REST và phiên WebSocket Gateway; User-Agent và Super Properties tự khớp chuẩn Apple Safari theo phiên bản iOS của máy.
4. **Chuỗi xử lý Voice / Audio / Video thời gian thực:**
   - Kết nối Discord Gateway chính (`Op 2 IDENTIFY`) -> nhận `READY` -> gửi `Op 4 VOICE_STATE_UPDATE` vào phòng Voice -> nhận `VOICE_STATE_UPDATE` + `VOICE_SERVER_UPDATE` -> bắt tay Voice Gateway v8 (`DiscordVoiceWebSocket` với cơ chế tự xoay ứng viên URL & giao thức dự phòng) -> thiết lập DAVE E2EE MLS (`DaveFFI` / `dave_jni`) -> phát luồng âm thanh Opus (48kHz stereo, khung 20ms) và luồng video H.264 (Go Live / Fake Cam).

---

## 4. Cấu Trúc Thư Mục Dự Án

```text
.
├── .github/workflows/
│   ├── ios-build.yml                # Tự động build Rust DaveFFI + Discord.ipa + QTSupport.ipa
│   ├── ios-share.yml                # Chạy thử bản iOS Simulator trên đám mây
│   └── android-build.yml            # Tự động build Rust dave_jni + DiscordTool-Android.apk
├── Assets.xcassets/                 # Biểu tượng ứng dụng iOS
├── DaveFFI/                         # Thư viện Rust lõi (DAVE E2EE, Opus, WebRTC, XChaCha20)
│   ├── Cargo.toml
│   ├── include/dave_ffi.h           # C Bridging Header cho Swift
│   └── src/
│       ├── lib.rs
│       └── webrtc_transport.rs
├── Sources/
│   ├── Discord/                     # Ứng dụng iOS chính (com.quocthang.discord)
│   │   ├── app.swift                # Core AppState, Voice/Music/Treo Room, Guild Picker
│   │   ├── SecurityEngine.swift     # License, Remote Config Vault, DiscordTokenSessionPool
│   │   ├── ModernViews.swift        # Giao diện chính, Tab Tokens/Spam/Nuke/Settings/OTA
│   │   ├── ModernDesignSystem.swift # Thành phần thiết kế UI dùng chung
│   │   ├── LiveMicAndDSP.swift      # AVAudioEngine, Live Mic, DSP & Voice Changer
│   │   ├── VideoStreamEngine.swift  # Go Live Stream, Fake Cam & H.264 Full-Video Cache
│   │   ├── FakeGameEngine.swift     # Rich Presence & Custom Game Gateway
│   │   ├── InviteQuestEngine.swift  # Invite Quest, BXH tuần & Giftcode
│   │   └── SupportChatEngine.swift  # Live Support Chat & AI Assistant phía người dùng
│   └── SupportApp/                  # Ứng dụng iOS cho Đội Support (com.quocthang.support)
│       ├── SupportCoreEngine.swift  # Bảo mật Keychain AES-GCM & đồng bộ ticket
│       └── SupportAppViews.swift    # Giao diện nhận đơn, chat, check key & cấp key
├── android/                         # Ứng dụng Android (Kotlin + Jetpack Compose)
│   ├── dave_jni/                    # Rust JNI wrapper gọi lõi DaveFFI
│   └── app/src/main/java/com/quocthang/discord/
│       ├── audio/                   # AudioStreamEngine, VoiceDspProcessor, FakeCamVideoEngine
│       ├── discord/                 # DiscordApiClient, DiscordVoiceEngine, StudioController
│       ├── nativebridge/            # DaveNative.kt (JNI bindings)
│       ├── overlay/                 # DiscordOverlayService & DiscordAppWatcherService
│       ├── security/                # LicenseManager, SecurityEngine, InviteQuestManager
│       ├── support/                 # SupportChatManager
│       └── ui/                      # MainScreen, DiscordLoginSheet, QrImageDecoder, Dialogs
├── bot_sell_key/                    # Bot Discord bán & cấp License Key tự động
│   ├── bot_sell_key.py
│   ├── requirements.txt
│   └── chay_bot.bat
├── file server cloudflare.txt       # Toàn bộ mã nguồn Cloudflare Worker & Admin Dashboard
├── project.yml                      # Cấu hình XcodeGen (2 target: Discord & QTSupport)
├── info.plist                       # Info.plist cho Discord.ipa
└── support_info.plist               # Info.plist cho QTSupport.ipa
```

---

## 5. Build & CI/CD (GitHub Actions + Triển Khai)

### 5.1. Build iOS tự động trên GitHub Actions ([`ios-build.yml`](.github/workflows/ios-build.yml))
- Kích hoạt tự động mỗi khi `push` lên nhánh `main` hoặc chạy thủ công qua **Actions → Build iOS App → Run workflow**.
- Quy trình chạy trên `macos-15`:
  1. Cài Rust target `aarch64-apple-ios` và biên dịch `DaveFFI` → `DaveFFI/lib/libdave_ffi.a`.
  2. Tự động tăng `CFBundleVersion` & `CFBundleShortVersionString` hỗ trợ ghi đè OTA.
  3. Sinh project bằng `xcodegen generate` và biên dịch Release cho cả 2 target: **`Discord`** và **`QTSupport`**.
  4. Ký tự động `Discord.app` nếu kho có cấu hình GitHub Secrets:
     - `IOS_P12_BASE64`
     - `IOS_P12_PASSWORD`
     - `IOS_MOBILEPROVISION_BASE64`
  5. In mã SHA-256 phần `__TEXT,__text` phục vụ đối chiếu toàn vẹn và xuất 2 artifact: **`Discord-IPA`** & **`QTSupport-IPA`**.

### 5.2. Build Android tự động trên GitHub Actions ([`android-build.yml`](.github/workflows/android-build.yml))
- Kích hoạt khi có thay đổi trong `android/**` hoặc `DaveFFI/**`, hoặc chạy thủ công qua **Actions → Build Android APK → Run workflow**.
- Quy trình chạy trên `ubuntu-latest`:
  1. Cài JDK 17, Android SDK 35, NDK 27 và `cargo-ndk`.
  2. Biên dịch `android/dave_jni` thành `libdave_jni.so` cho cả `arm64-v8a` và `armeabi-v7a`.
  3. Biên dịch `gradle assembleRelease` (hỗ trợ ký bằng keystore riêng qua GitHub Secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) và xuất artifact **`DiscordTool-Android-APK`**.

### 5.3. Triển khai Cloudflare Worker
1. Tạo một Cloudflare Worker mới và gắn KV Namespace (và R2 bucket nếu lưu trữ file `.ipa` OTA) theo biến môi trường cấu hình trong [`file server cloudflare.txt`](file%20server%20cloudflare.txt).
2. Dán nội dung [`file server cloudflare.txt`](file%20server%20cloudflare.txt) vào trình soạn thảo Worker và nhấn **Deploy**.
3. Sau khi cập nhật Worker, các ứng dụng iOS/Android sẽ tự nhận cấu hình mới ở lần làm mới permit/OTA tiếp theo.

### 5.4. Chạy Bot Bán Key Tự Động
```bash
cd bot_sell_key
pip install -r requirements.txt
python bot_sell_key.py
```
Trên Windows có thể chạy nhanh bằng [`bot_sell_key/chay_bot.bat`](bot_sell_key/chay_bot.bat). Ở lần khởi chạy đầu tiên, nhập thông tin cấu hình trực tiếp theo hướng dẫn trên cửa sổ dòng lệnh.

---

## 6. Ghi Chú Bảo Mật & Vận Hành

- **Không đưa thông tin nhạy cảm lên Git công khai:** Giữ các tệp cấu hình runtime (`bot_sell_config.json`, `bot_sell_data.json`), chứng chỉ ký `.p12`, `.mobileprovision`, `.jks` và các khóa API trong GitHub Secrets hoặc Cloudflare Environment Secrets.
- **Đồng bộ Client & Worker:** Khi cập nhật thay đổi giao thức hoặc danh sách route trong `file server cloudflare.txt`, cần deploy lại Cloudflare Worker song song với việc phát hành bản build IPA/APK mới.
- **Trách nhiệm sử dụng:** Kho mã nguồn phục vụ mục đích phát triển, nghiên cứu kỹ thuật xử lý âm thanh/video thời gian thực, DAVE E2EE và xây dựng hệ thống quản lý bản quyền đa nền tảng; người vận hành tự chịu trách nhiệm tuân thủ điều khoản dịch vụ của các nền tảng bên thứ ba.
