<!--
SPDX-FileCopyrightText: 2026 Tzu-Ting Lin

SPDX-License-Identifier: AGPL-3.0-or-later
-->
# 3. Core RPC 指令命名統一規範：`domain.snake_case` (Core RPC Naming Convention)

* **狀態 (Status)**：已接受 (Accepted)
* **日期 (Date)**：2026-12
* **決策者 (Deciders)**：Tzu-Ting Lin (@RyanLin-InfEvo), Antigravity AI Pair

---

## 背景與問題脈絡 (Context)

隨著 Lyra Core 的指令集於本 ADR 撰寫基準時成長至 106 個已註冊 RPC（截至 Phase 2 完成已擴展至 120 個：67 個 PascalCase + 53 個 `domain.snake_case`，詳見 [core_api_reference.md](../api/core_api_reference.md)），指令命名在歷史演進過程中出現兩套並行的風格：

1. **早期實體與關聯 CRUD（67 個指令）**：採用 `VerbNoun` 形式的 **PascalCase**，包含：
   - `album_handlers.cpp`（7 個：`CreateAlbum`, `UpdateAlbum`, `GetAlbum`, `ListAlbums`, `DeleteAlbum`, `GetAlbumTracks`, `GetAlbumsByTitle`）
   - `artist_handlers.cpp`（8 個：`CreateArtist`, `UpdateArtist`, `GetArtist`, `ListArtists`, `DeleteArtist`, `GetArtistTracks`, `GetArtistAlbums`, `GetArtistsByName`）
   - `asset_handlers.cpp`（6 個：`CreateAsset`, `UpdateAsset`, `GetAsset`, `ListAssets`, `IngestAsset`, `GetResourcePath`）
   - `audio_handlers.cpp`（5 個：`CreateAudio`, `UpdateAudio`, `GetAudio`, `ListAudio`, `GetAudioVersions`）
   - `image_handlers.cpp`（12 個：`GetAlbumCover` ~ `ListImages`）
   - `playlist_handlers.cpp`（10 個：`CreatePlaylist` ~ `GetPlaylistsByTitle`）
   - `track_handlers.cpp`（13 個：`CreateTrack` ~ `UpdateTrackAlbum`）
   - `work_handlers.cpp`（6 個：`CreateWork` ~ `GetWorksByTitle`）
2. **近期新增之子系統與領域服務（39 個指令）**：採用 **`domain.snake_case`**，包含：
   - `audio.*`（13 個，音訊播放引擎）
   - `cas.*`（4 個，CAS 儲存維護）
   - `db.*`（5 個，SQLite 維護與探索）
   - `library.*`（1 個，`library.query_tracks`）
   - `source_data.*`（2 個，來源追蹤）
   - `system.*`（2 個，系統設定）
   - `tag.*`（8 個，標籤系統）
   - `text.*`（4 個，文本與歌詞）

在 Phase 2 規格書初稿中，同一領域內同時出現了 `GetTrackArtists`／`MergeArtist`／`SplitArtist` 與 `artist.list_aliases`／`artist.add_alias` 的混用，若不在此時確立單一命名規範，跨領域擴充與自動化工具（路由分組、Mock Bridge、API 文件檢核、日誌與遙測篩選）的認知與維護成本將持續放大。

---

## 決策內容 (Decision)

1. **所有新增 Core RPC 指令全面採用 `domain.snake_case`**：
   - 自 Phase 1.5 的 `library.query_tracks` 與 Phase 2 起，所有新註冊的 Core RPC 指令 **必須** 遵循 `<domain>.<verb_noun>` 的全小寫 `domain.snake_case` 命名規範，與既有 `audio.*`、`cas.*`、`db.*`、`tag.*`、`text.*`、`source_data.*`、`system.*` 保持一致。
   - `<domain>` 應對應邏輯領域單數名詞或子系統前綴（例如 `library.*`、`track.*`、`artist.*`、`album.*`、`work.*`、`playlist.*`、`audio.*`、`cas.*`、`db.*`、`tag.*`、`text.*`、`source_data.*`、`system.*`）。
   - `<verb_noun>` 使用精確且語意對稱的動作詞（如 `get_*`、`list_*`、`query_*`、`set_*`、`add_*`、`remove_*`、`preview_*`、`merge`、`split`、`resolve_*`）。
   - Phase 2 依本規範已實作 9 個新增指令（另有 2 個延後實作）：
     - 已實作（9 個）：
       - `track.get_artists`、`track.set_artists`
       - `artist.list_aliases`、`artist.add_alias`、`artist.remove_alias`、`artist.resolve_name`
       - `artist.preview_merge`、`artist.merge`、`artist.split`
     - 規劃保留／尚未實作（Deferred，2 個）：`track.get_tracks_artists`、`artist.preview_split`

2. **嚴格保留既有 67 個 PascalCase 指令之向下相容性 (Strict Backwards Compatibility)**：
   - 既有已註冊的 67 個 PascalCase 指令**不得進行破壞性更名或移除**。
   - 既有的 Python 整合測試、Flutter `CoreMusicService` / `LyraBridge`、`MockLyraBridge` 與外部 CLI 呼叫端可持續無縫運作。
   - 若未來對舊有 PascalCase 指令進行功能擴充（如 Phase 2 擴充 `ProbeTrackMetadata` 與 `ImportTrack` 的選填參數），仍維持原指令名稱與向下相容的 JSON 契約。

3. **禁止同一新功能混用雙風格**：
   - 在任何新 PR、規格書或子系統設計中，禁止再新增任何 PascalCase 指令名稱。
   - 每次新增 Core RPC 時，須同步更新 [docs/api/core_api_reference.md](../api/core_api_reference.md) 的「指令索引」與對應領域章節。

---

## 結果與權衡 (Consequences)

### 正向效益 (Positive Consequences)
* **命名空間清晰且具可擴展性**：`domain.snake_case` 天然具備前綴分組能力，便於在日誌過濾、權限/快慢通道分流（例如音訊快通道 `audio.*` 與 I/O 慢通道）、`CommandRegistry` 稽核與文件分類中快速識別歸屬領域。
* **零破壞性遷移成本**：保留既有 67 個 PascalCase 指令避免大規模重寫既有測試、Bridge 與 UI 呼叫點，將風險降至最低。
* **消除新功能內部風格分裂**：Phase 2 起所有 `track.*`、`artist.*`、`library.*` 指令風格完全一致，降低開發者記憶負擔。

### 負向影響與權衡考量 (Trade-offs / Considerations)
* **新舊並存期的雙風格現象**：在舊指令未廢棄前，同一實體領域仍會同時存在歷史 PascalCase 指令（如 `GetArtist`、`DeleteArtist`）與新增 `domain.snake_case` 指令（如 `artist.merge`、`artist.list_aliases`）。此權衡已於文件與 `core_api_reference.md` 中明示，屬於可接受之歷史相容代價。

---

## 未來演進方向 (Future Evolution)

* 短期與中期維持 67 個歷史 PascalCase 指令穩定不變，不額外建立雙重別名（避免 `CommandRegistry` 膨脹與測試矩陣加倍）。
* 若未來進入 `v2.0` 重大協議改版，再評估是否提供統一的 `domain.snake_case` 別名映射與棄用期程。
