<!--
SPDX-FileCopyrightText: 2026 Tzu-Ting Lin

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Lyra Core API 參考手冊 (API Reference)

版本：`v1.0.0`  
適用核心：`Lyra Core Engine`  
最後更新時間：2026-12-23

---

## 目錄 (Table of Contents)

- [1. 協議總覽 (Protocol Overview)](#1-協議總覽-protocol-overview)
  - [1.1 C-ABI 進入點與記憶體契約](#11-c-abi-進入點與記憶體契約)
  - [1.2 通訊信封格式 (Envelope Schema)](#12-通訊信封格式-envelope-schema)
  - [1.3 全域錯誤代碼表 (Error Types)](#13-全域錯誤代碼表-error-types)
  - [1.4 通用分頁參數 (Pagination)](#14-通用分頁參數-pagination)
- [2. 指令索引 (Command Index)](#2-指令索引-command-index)
- [3. 領域指令規格 (Domain Commands)](#3-領域指令規格-domain-commands)
  - [3.1 Track 曲目領域](#31-track-曲目領域)
  - [3.2 Artist & Album 演出者與專輯領域](#32-artist--album-演出者與專輯領域)
  - [3.3 Work 音樂作品領域](#33-work-音樂作品領域)
  - [3.4 Playlist & Playlist-Track 播放清單領域](#34-playlist--playlist-track-播放清單領域)
  - [3.5 Asset & CAS 檔案資產領域](#35-asset--cas-檔案資產領域)
  - [3.6 Audio 聲學實體領域](#36-audio-聲學實體領域)
  - [3.7 Track-Artist & Track-Album 曲目關聯領域](#37-track-artist--track-album-曲目關聯領域)
  - [3.8 Cover Art 封面圖像領域](#38-cover-art-封面圖像領域)
  - [3.9 Text & Entity_Text 文本與歌詞領域](#39-text--entity_text-文本與歌詞領域)
  - [3.10 System Config 系統設定領域](#310-system-config-系統設定領域)
  - [3.11 Tag 標籤領域](#311-tag-標籤領域)
  - [3.12 Source Data 來源追蹤領域](#312-source-data-來源追蹤領域)
  - [3.13 Library 曲庫聚合查詢領域](#313-library-曲庫聚合查詢領域)
  - [3.14 CAS 儲存維護領域](#314-cas-儲存維護領域)
  - [3.15 Database 資料庫維護領域](#315-database-資料庫維護領域)
- [4. 音訊播放引擎指令 (Audio Engine Controls)](#4-音訊播放引擎指令-audio-engine-controls)
- [5. 事件推送規格 (Event Callbacks)](#5-事件推送規格-event-callbacks)

---

## 1. 協議總覽 (Protocol Overview)

### 1.1 C-ABI 進入點與記憶體契約

Lyra 核心以 C 語言符號界面（C-ABI）對外暴露進入點，標頭檔定義於 [core/include/lyra_c_api.h](../../core/include/lyra_c_api.h)。

```c
#ifdef __cplusplus
extern "C" {
#endif

int lyra_init(const char *storage_root);
int lyra_deinit(void);
char *lyra_dispatch(const char *json_request);
void lyra_free_string(char *str);

typedef void (*LyraEventCallback)(const char *json_event, void *user_data);
typedef void (*LyraOwnedEventCallback)(char *json_event, void *user_data);
void lyra_register_event_callback(LyraEventCallback callback, void *user_data);
void lyra_register_owned_event_callback(LyraOwnedEventCallback callback, void *user_data);

#ifdef __cplusplus
}
#endif
```

#### 介面語意與記憶體管理契約

| 函式 | 輸入參數 | 回傳值 | 記憶體責任說明 |
| :--- | :--- | :--- | :--- |
| `lyra_init` | `storage_root`: 儲存庫根目錄路徑 | `0` (成功) / `-1` (失敗) | 呼叫端持有輸入字串指標，函式返回後核心不保留引用。 |
| `lyra_deinit` | `void` | `0` (成功) / `-1` (失敗) | 卸載核心路由器、清除已註冊之事件回調（等待執行中回調結束）並釋放本機音訊子系統資源。 |
| `lyra_dispatch` | `json_request`: JSON 格式請求字串 | UTF-8 JSON 回應字串指標 | 核心分配回傳字串記憶體。**呼叫端讀取完成後，必須調用 `lyra_free_string` 釋放該指標**。 |
| `lyra_free_string` | `str`: 欲釋放的字串指標 | `void` | 專責釋放 `lyra_dispatch` 回傳及 `lyra_register_owned_event_callback` 傳入的記憶體。傳入 `NULL` 為安全無操作。 |
| `lyra_register_event_callback` | `callback`: 同步事件回調函式<br>`user_data`: 自訂使用者指標 | `void` | 適用於同步回調（如 C/Python `ctypes`）。`json_event` 僅在當次呼叫訊框內有效；傳入 `NULL` 或替換 `(callback, user_data)` 時會等待執行中回調結束。 |
| `lyra_register_owned_event_callback` | `callback`: 非同步事件回調函式<br>`user_data`: 自訂使用者指標 | `void` | 適用於非同步 FFI 監聽器（如 Dart `NativeCallable.listener`）。核心以獨立記憶體配置 `json_event` 並轉移所有權，**呼叫端處理完畢後必須調用 `lyra_free_string` 釋放**；傳入 `NULL` 或替換 `(callback, user_data)` 時會等待執行中回調結束。 |

---

### 1.2 通訊信封格式 (Envelope Schema)

所有透過 `lyra_dispatch` 傳輸的資料均封裝於 JSON 信封中。

#### 請求信封 (Request Envelope)

```json
{
  "command": "GetTrack",
  "params": {
    "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b"
  }
}
```

- `command` (`string`, 必填)：目標執行的指令名稱。
- `params` (`object`, 選填)：指令所需的參數物件。若無參數可帶 `{}` 或省略。

#### 成功回應信封 (Success Envelope)

```json
{
  "code": 200,
  "data": {
    "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "title": "Winter Wind"
  },
  "message": "Get Track success."
}
```

- `code` (`integer`)：HTTP 狀態碼語意。查詢與更新為 `200`，建立資源為 `201`。
- `data` (`object` | `array`)：指令回傳的資料主體。
- `message` (`string`, 選填)：操作結果簡要說明。

#### 錯誤回應信封 (Error Envelope)

```json
{
  "code": 400,
  "error": {
    "type": "MissingParameter",
    "message": "Missing required parameter 'pcm_hash'"
  }
}
```

- `code` (`integer`)：錯誤對應的 HTTP 狀態碼（`400`, `404`, `409`, `500`, `503`）。
- `error.type` (`string`)：錯誤類型列舉代碼。
- `error.message` (`string`)：錯誤成因說明。

---

### 1.3 全域錯誤代碼表 (Error Types)

| 狀態碼 | ErrorType | 說明 |
| :---: | :--- | :--- |
| **400** | `InvalidValue` | 參數格式錯誤、型別不匹配或欄位數值無效。 |
| **400** | `MissingParameter` | 缺少執行該指令所必需的參數。 |
| **400** | `InvalidCommandFormat` | 請求信封格式錯誤，缺少 `command` 欄位或型別不為字串。 |
| **400** | `OutOfRange` | 數值超出限制區間（如分頁 limit、起訖年份順序錯誤、文本超過 2 MiB）。 |
| **400** | `OperationFailed` | 伺服器端檔案系統讀寫、重入衝突或資源操作失敗。 |
| **404** | `TrackNotFound` | 找不到指定 `id` 的曲目。 |
| **404** | `ArtistNotFound` | 找不到指定 `id` 的演出者。 |
| **404** | `AlbumNotFound` | 找不到指定 `id` 的專輯。 |
| **404** | `WorkNotFound` | 找不到指定 `id` 的作品。 |
| **404** | `PlaylistNotFound` | 找不到指定 `id` 的播放清單。 |
| **404** | `TagNotFound` | 找不到指定 `id` 的標籤。 |
| **404** | `AssetNotFound` | 找不到指定 `file_hash` 的檔案資產。 |
| **404** | `AudioNotFound` | 找不到指定 `pcm_hash` 的聲學實體。 |
| **404** | `RelationNotFound` | 找不到指定的實體關聯（如 Track-Artist、Playlist-Track、Entity-Tag 或 Entity-Text 關聯）。 |
| **404** | `UnknownCommand` | 核心路由器未註冊該指令名稱。 |
| **404** | `NotFound` | 通用資源未找到（如實體存在但無任何封面、或 `SourceData` 不存在）。 |
| **409** | `Conflict` | 違反唯一性約束（如重複的 ISWC 代碼），或 `text.get` 實體查詢符合多筆結果產生歧義。 |
| **500** | `DatabaseError` | 資料庫執行異常或系統錯誤。 |
| **503** | `DeviceUnavailable` | 音訊輸出設備不可用、已拔除或無法初始化。 |

---

### 1.4 通用分頁參數 (Pagination)

所有列表查詢指令（以 `List` 為前綴）均支援統一的分頁與過濾參數：

#### 請求參數

| 欄位 | 型別 | 必填 | 預設值 | 規範與說明 |
| :--- | :--- | :---: | :---: | :--- |
| `offset` | `integer` | 否 | `0` | 起始偏移量，需滿足 `offset >= 0`。 |
| `limit` | `integer` | 否 | `20` | 單頁筆數限制，需滿足 `1 <= limit <= 100`。 |
| `search` | `string` | 否 | `null` | 關鍵字模糊過濾字串。核心將自動修剪前後空白。 |

#### 回應結構 (`data` 物件)

```json
{
  "code": 200,
  "data": {
    "items": [
      { "id": "uuid-1" },
      { "id": "uuid-2" }
    ],
    "total": 42
  }
}
```

---

## 2. 指令索引 (Command Index)

本索引完整列出目前於 `CommandRegistry` 註冊之全部 **120 個核心指令**（包含 67 個既有向下相容的 PascalCase 指令，以及 53 個 `domain.snake_case` 指令；所有新增指令均遵循 [ADR 0003](../adr/0003-core-rpc-naming-convention.md) 統一採用 `domain.snake_case`）：

| # | 領域分類 | 指令名稱 (Command) | 說明 |
| :---: | :--- | :--- | :--- |
| 1 | Track | `CreateTrack` | 建立曲目實體並綁定 PCM Hash |
| 2 | Track | `UpdateTrack` | 更新曲目中繼資料 |
| 3 | Track | `GetTrack` | 依 UUID 取得曲目詳情 |
| 4 | Track | `ListTracks` | 分頁查詢曲目列表 |
| 5 | Track | `GetTracksByTitle` | 依標題搜尋曲目 |
| 6 | Track | `ProbeTrackMetadata` | 唯讀探測待匯入音檔內嵌標籤、規格與 CAS 查重狀態 |
| 7 | Track | `ImportTrack` | 執行音訊檔案匯入管線 |
| 8 | Artist | `CreateArtist` | 建立演出者實體 |
| 9 | Artist | `UpdateArtist` | 更新演出者中繼資料 |
| 10 | Artist | `GetArtist` | 依 UUID 取得演出者詳情 |
| 11 | Artist | `ListArtists` | 分頁查詢演出者列表 |
| 12 | Artist | `GetArtistsByName` | 依名稱搜尋演出者 |
| 13 | Artist | `GetArtistTracks` | 依演出者 UUID 查詢關聯曲目清單 |
| 14 | Artist | `GetArtistAlbums` | 依演出者 UUID 查詢關聯專輯清單 |
| 15 | Artist | `DeleteArtist` | 刪除演出者實體 |
| 16 | Album | `CreateAlbum` | 建立專輯實體 |
| 17 | Album | `UpdateAlbum` | 更新專輯發行資料 |
| 18 | Album | `GetAlbum` | 依 UUID 取得專輯詳情 |
| 19 | Album | `ListAlbums` | 分頁查詢專輯列表 |
| 20 | Album | `GetAlbumsByTitle` | 依標題搜尋專輯 |
| 21 | Album | `GetAlbumTracks` | 依專輯 UUID 查詢收錄曲目清單 |
| 22 | Album | `DeleteAlbum` | 刪除專輯實體 |
| 23 | Work | `CreateWork` | 建立音樂作品實體 |
| 24 | Work | `UpdateWork` | 更新音樂作品中繼資料 |
| 25 | Work | `GetWork` | 依 UUID 取得作品詳情 |
| 26 | Work | `ListWorks` | 分頁查詢音樂作品列表 |
| 27 | Work | `GetWorksByTitle` | 依標題搜尋音樂作品 |
| 28 | Work | `DeleteWork` | 刪除音樂作品實體 |
| 29 | Playlist | `CreatePlaylist` | 建立播放清單實體 |
| 30 | Playlist | `UpdatePlaylist` | 更新播放清單名稱與描述 |
| 31 | Playlist | `GetPlaylist` | 依 UUID 取得播放清單詳情 |
| 32 | Playlist | `ListPlaylists` | 分頁查詢播放清單列表 |
| 33 | Playlist | `GetPlaylistsByTitle` | 依標題搜尋播放清單 |
| 34 | Playlist | `DeletePlaylist` | 刪除播放清單實體 |
| 35 | Playlist-Track | `AddPlaylistTrack` | 新增曲目至播放清單 |
| 36 | Playlist-Track | `RemovePlaylistTrack` | 從播放清單中移除曲目 |
| 37 | Playlist-Track | `GetPlaylistTracks` | 取得播放清單內曲目 UUID 清單 |
| 38 | Playlist-Track | `ReorderPlaylistTracks` | 原子化重新排序播放清單曲目 |
| 39 | Asset | `CreateAsset` | 註冊實體檔案資產 |
| 40 | Asset | `UpdateAsset` | 更新檔案資產中繼資料 |
| 41 | Asset | `GetAsset` | 依檔案 SHA-256 取得資產詳情 |
| 42 | Asset | `ListAssets` | 分頁查詢實體資產列表 |
| 43 | Asset | `IngestAsset` | 匯入本機檔案至 CAS 儲存區 |
| 44 | Asset | `GetResourcePath` | 解析音訊資產本機絕對檔案路徑 |
| 45 | Audio | `CreateAudio` | 登記聲學特徵實體 |
| 46 | Audio | `UpdateAudio` | 更新聲學實體中繼資料 |
| 47 | Audio | `GetAudio` | 取得聲學實體詳情（含關聯檔案陣列） |
| 48 | Audio | `ListAudio` | 分頁查詢聲學實體列表 |
| 49 | Audio | `GetAudioVersions` | 取得星狀拓撲音訊版本家族（含關聯檔案陣列） |
| 50 | Track-Artist | `AddTrackArtist` | 建立曲目與演出者之多對多關聯 |
| 51 | Track-Artist | `UpdateTrackArtist` | 更新演出者在曲目中的角色與順位 |
| 52 | Track-Artist | `RemoveTrackArtist` | 解除曲目與演出者的關聯 |
| 53 | Track-Album | `AddTrackAlbum` | 建立曲目與專輯之收錄關聯、曲序與選填碟片號（`disc_number`） |
| 54 | Track-Album | `UpdateTrackAlbum` | 更新曲目於專輯中之曲序（`position`）與／或碟片號（`disc_number`） |
| 55 | Track-Album | `RemoveTrackAlbum` | 解除曲目與指定專輯（或全部專輯）之關聯 |
| 56 | Cover Art | `GetAlbumCover` | 解析專輯封面路徑（含曲目回退機制） |
| 57 | Cover Art | `GetTrackCover` | 解析曲目封面路徑（含專輯回退機制） |
| 58 | Cover Art | `GetArtistCover` | 解析演出者頭像路徑（含專輯／曲目回退機制） |
| 59 | Cover Art | `GetPlaylistCover` | 解析播放清單封面路徑（含曲目回退機制） |
| 60 | Cover Art | `GetTagCover` | 解析標籤封面路徑（含標記項目回退機制） |
| 61 | Cover Art | `GetWorkCover` | 解析作品封面路徑（含關聯曲目／專輯回退機制） |
| 62 | Cover Art | `GetCollectionCoverTiles` | 取得集合實體之自訂封面或馬賽克拼貼圖磚（支援 `playlist`/`tag`/`album`/`artist`/`work`） |
| 63 | Cover Art | `GetEntityImages` | 取得實體關聯之所有圖像資產清單（依語意角色排序） |
| 64 | Cover Art | `IngestImage` | 驗證並匯入本機圖片至 CAS 與圖像資料庫 |
| 65 | Cover Art | `SetEntityImage` | 綁定或替換實體與圖像的關聯角色 |
| 66 | Cover Art | `UnlinkEntityImage` | 解除實體與圖像之關聯 |
| 67 | Cover Art | `ListImages` | 分頁列舉與搜尋圖庫或實體候選圖像清單 |
| 68 | Text / Lyrics | `text.save` | 儲存 UTF-8 文本至 CAS 或掛載既有 `text_hash` 至實體 |
| 69 | Text / Lyrics | `text.get` | 取得單筆文本內容（支援 `text_hash` 精準查詢或實體條件查詢，多筆歧義回 `409 Conflict`） |
| 70 | Text / Lyrics | `text.get_entity_texts` | 列舉實體關聯之所有文本中繼資料（不含檔案內容） |
| 71 | Text / Lyrics | `text.unlink` | 解除實體與特定文本之關聯（用於刪除舊版本或撤銷自動匯入） |
| 72 | System Config | `system.get_config` | 取得系統設定完整快照 |
| 73 | System Config | `system.set_config` | 部分更新並持久化系統設定（含 pre-flight 與回滾） |
| 74 | Tag | `tag.list` | 分頁查詢標籤列表（支援 `category` 過濾） |
| 75 | Tag | `tag.create` | 建立標籤實體 |
| 76 | Tag | `tag.update` | 更新標籤名稱、分類與色彩 |
| 77 | Tag | `tag.delete` | 刪除標籤實體 |
| 78 | Tag | `tag.assign` | 將標籤掛載至指定實體 |
| 79 | Tag | `tag.remove` | 解除實體與標籤之關聯 |
| 80 | Tag | `tag.get_entity_tags` | 取得實體關聯之所有標籤 |
| 81 | Tag | `tag.get_entities` | 依標籤查詢已標記之實體清單 |
| 82 | Source Data | `source_data.get_by_asset` | 依檔案雜湊取得來源追蹤記錄 |
| 83 | Source Data | `source_data.create` | 為既有檔案資產建立來源追蹤記錄 |
| 84 | Library | `library.query_tracks` | 單次 CTE + FTS5 全文搜尋、多維過濾、排序與批次投影查詢曲目列表 |
| 85 | CAS Maintenance | `cas.stats` | 取得 CAS 物件數、各類型容量、磁碟比對與孤兒統計 |
| 86 | CAS Maintenance | `cas.verify_all` | 掃描並以 SHA-256 驗證全部 CAS 檔案完整性 |
| 87 | CAS Maintenance | `cas.prune_orphans` | 乾跑列舉或清理未被引用的孤兒 CAS 資產（支援 `file_hashes` 與選填上層 `Audio`/`Image`/`Text` 回收旗標） |
| 88 | CAS Maintenance | `cas.clear_waveforms` | 清除本機波形快取目錄中之 `.bin` 快取檔 |
| 89 | Database | `db.stats` | 取得 SQLite 檔案容量、WAL、Schema 版本與全部 21 張資料表筆數統計（含 `Artist_Alias`） |
| 90 | Database | `db.browse_table` | 透過編譯期白名單安全分頁瀏覽與搜尋指定資料表列資料 |
| 91 | Database | `db.checkpoint` | 執行 `PRAGMA wal_checkpoint(TRUNCATE)` 刷回 WAL 頁框 |
| 92 | Database | `db.vacuum` | 執行 `VACUUM` 壓縮重整資料庫檔案並回收閒置空間 |
| 93 | Database | `db.integrity_check` | 執行 `PRAGMA integrity_check` 驗證 SQLite B-Tree 與索引完整性 |
| 94 | Audio Engine | `audio.play` | 起播指定音訊來源 |
| 95 | Audio Engine | `audio.pause` | 暫停當前播放 |
| 96 | Audio Engine | `audio.resume` | 恢復播放 |
| 97 | Audio Engine | `audio.seek` | 跳轉播放進度 |
| 98 | Audio Engine | `audio.stop` | 停止播放並重置進度 |
| 99 | Audio Engine | `audio.set_volume` | 設定軟體輸出音量 |
| 100 | Audio Engine | `audio.get_state` | 取得播放引擎即時狀態快照 |
| 101 | Audio Engine | `audio.preload_next` | 預載下一首曲目（無縫切換） |
| 102 | Audio Engine | `audio.queue_next` | 預載下一首曲目（`audio.preload_next` 同義別名） |
| 103 | Audio Engine | `audio.list_devices` | 列舉本機可用音訊輸出設備清單 |
| 104 | Audio Engine | `audio.set_output_device` | 切換實體音訊輸出設備 |
| 105 | Audio Engine | `audio.compare_versions` | 比對音訊版本規格並推薦母帶版本 |
| 106 | Audio Engine | `audio.get_waveform` | 取得時域波形峰值與 RMS 數據 |
| 107 | Audio | `audio.set_family_root` | 原子化將單層星狀拓撲家族中的指定音訊流升格為根母帶（root master） |
| 108 | Track | `track.delete` | 刪除曲目實體與其級聯關聯（保留底層 `Audio` 與 `Asset`） |
| 109 | Audio | `audio.delete` | 刪除未受曲目或子版本參照之 `Audio` 記錄（否則回傳 `409 Conflict`） |
| 110 | Asset | `asset.delete` | 刪除未受 `Image`/`Text` 參照且非任何 `Audio` 唯一容器之 `Asset` 記錄（否則回傳 `409 Conflict`） |
| 111 | Track | `track.get_by_pcm_hash` | 依 `pcm_hash` 唯讀查詢參照該聲學實體之曲目清單 |
| 112 | Track-Artist | `track.get_artists` | 依標準優先順序唯讀查詢曲目所有關聯演出者 |
| 113 | Track-Artist | `track.set_artists` | 原子替換曲目的完整演出者名單 |
| 114 | Artist | `artist.list_aliases` | 查詢演出者別名清單（支援選填 `artist_id` 過濾） |
| 115 | Artist | `artist.add_alias` | 為指定演出者新增別名（拒絕自我別名與同演出者重複正規化別名） |
| 116 | Artist | `artist.remove_alias` | 移除指定演出者別名並更新所屬實體 `Entity.updated_at` |
| 117 | Artist | `artist.resolve_name` | 依正規化規則解析演出者名稱（比對主名與別名） |
| 118 | Artist | `artist.preview_merge` | 唯讀預覽合併演出者之曲目遷移、角色／順位衝突、附屬資產與別名變更 |
| 119 | Artist | `artist.merge` | 於單一原子交易內將多個來源演出者合併至目標演出者 |
| 120 | Artist | `artist.split` | 於單一原子交易內將複合演出者拆分並重掛至多個目標演出者 |

---

## 3. 領域指令規格 (Domain Commands)

### 3.1 Track 曲目領域

#### `CreateTrack`
建立邏輯曲目實體並綁定聲學實體 PCM Hash。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `pcm_hash` | `string` | 是 | 64 字元長度之十六進位 SHA-256 PCM 雜湊值。 |
| `title` | `string` | 否 | 曲目標題（單行字串，上限 `512` bytes，不可為 `null`）。 |
| `work_id` | `string` | 否 | 所屬音樂作品 UUID（不可為 `null`）。 |
| `recording_year` | `integer` | 否 | 錄音年份（1 ~ 3000）。 |
| `recording_month` | `integer` | 否 | 錄音月份（1 ~ 12）。 |
| `recording_day` | `integer` | 否 | 錄音日期（1 ~ 31）。 |
| `recording_location` | `string` | 否 | 錄音地點文字說明（單行字串，上限 `512` bytes，不可為 `null`）。 |
| `duration` | `integer` | 否 | 曲目長度（毫秒，`0..4294967295` / `uint32_t`，不可為 `null`）。 |
| `isrc` | `string` | 否 | 國際標準錄音代碼 (ISRC)（單行字串，上限 `512` bytes，不可為 `null`）。 |
| `musicbrainz_id` | `string` | 否 | MusicBrainz Recording ID（單行字串，上限 `512` bytes，不可為 `null`）。 |
| `ytm_id` | `string` | 否 | YouTube Music 識別碼（單行字串，上限 `512` bytes，不可為 `null`）。 |
| `spotify_id` | `string` | 否 | Spotify 識別碼（單行字串，上限 `512` bytes，不可為 `null`）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "title": "Winter Wind"
  },
  "message": "Create Track success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `AudioNotFound`, `WorkNotFound`, `DatabaseError`

---

#### `UpdateTrack`
更新現有曲目實體欄位。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 曲目 UUID。 |
| `work_id` | `string \| null` | 否 | 關聯之 Work UUID；顯式傳入 `null` 可解除曲目與 Work 之關聯（空字串 `""` 將回傳 `InvalidValue`）。 |
| 其餘欄位 | - | 否 | 同 `CreateTrack`（至少需提供一項欲更新欄位；所有選填欄位皆不可為 `null`，僅 `work_id` 例外）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b"
  },
  "message": "Update Track success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `TrackNotFound`, `AudioNotFound`, `WorkNotFound`, `DatabaseError`

---

#### `GetTrack`
依 UUID 取得曲目詳細資訊。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 曲目 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "title": "Winter Wind",
    "work_id": null,
    "recording_year": 2024,
    "recording_month": 5,
    "recording_day": 12,
    "recording_location": "Berlin",
    "duration": 234000,
    "isrc": null,
    "musicbrainz_id": null,
    "ytm_id": null,
    "spotify_id": null,
    "created_at": "2026-09-01 10:00:00",
    "updated_at": "2026-09-01 10:00:00"
  }
}
```

**常見 Error Types**：`TrackNotFound`, `InvalidValue`

---

#### `ListTracks`
分頁查詢曲目清單。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
        "pcm_hash": "e3b0c442...",
        "title": "Winter Wind"
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `GetTracksByTitle`
依標題精確搜尋曲目。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `title` | `string` | 是 | 曲目標題字串。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
      "pcm_hash": "e3b0c442...",
      "title": "Winter Wind"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `track.get_by_pcm_hash`
依 `pcm_hash`（自動去除前後空白後須為 64 字元小寫十六進位 SHA-256 字串 `[0-9a-f]{64}`）唯讀查詢所有目前參照該聲學實體的曲目清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `pcm_hash` | `string` | 是 | 聲學實體 PCM 雜湊值（單行字串，會去除前後空白，須為 64 字元小寫十六進位 SHA-256 `[0-9a-f]{64}`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "tracks": [
      {
        "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
        "pcm_hash": "e3b0c442...",
        "work_id": null,
        "title": "Winter Wind",
        "artist_name": "Artist",
        "album_title": "Album",
        "duration": 240000
      }
    ]
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `DatabaseError`

---

#### `ProbeTrackMetadata`
唯讀探測本機音訊檔案的內嵌中繼資料標籤、聲學規格、CAS 既有資產查重狀態，以及可選的內嵌封面縮圖；**絕不寫入資料庫或 CAS 儲存區**，供 UI 匯入前預覽與單格勾選控制使用。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `source_path` | `string` | 是 | 本機音訊檔案絕對路徑（須為既有一般檔案，不可為目錄）。 |
| `include_cover_thumbnail` | `boolean` | 否 | 是否額外解碼產生內嵌封面縮圖（預設 `false`；不可為 `null`）。 |
| `cover_thumbnail_max_dim` | `integer` | 否 | 縮圖最大邊長像素，範圍 `32` 至 `512`（預設 `128`；僅於 `include_cover_thumbnail: true` 時生效，不可為 `null`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "source_path": "/music/single.flac",
    "file_name": "single.flac",
    "fallback_title": "single",
    "file_size": 24576000,
    "file_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "already_in_cas": false,
    "duration": 214.5,
    "sample_rate": 44100,
    "bit_depth": 16,
    "channels": 2,
    "format": "FLAC",
    "title": "Nocturne in E-flat major",
    "artist": "Frédéric Chopin",
    "raw_artists": ["Frédéric Chopin"],
    "album_artist": "Frédéric Chopin",
    "composer": "Frédéric Chopin",
    "album": "Nocturne in E-flat major",
    "raw_artist": "Frédéric Chopin",
    "raw_title": "Nocturne in E-flat major",
    "raw_album": "Nocturne in E-flat major",
    "date": "2026-07-14",
    "recording_year": 2026,
    "recording_month": 7,
    "recording_day": 14,
    "track_number": "1/1",
    "parsed_track_position": 1,
    "has_cover_art": true,
    "cover_width": 600,
    "cover_height": 600,
    "cover_codec": "mjpeg",
    "cover_thumbnail_base64": null,
    "cover_thumbnail_mime": null,
    "embedded_lyrics": [
      {
        "language": "jpn",
        "format": "lrc",
        "line_count": 32,
        "preview": "[00:12.00]靜夜裡的旋律..."
      }
    ]
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`（檔案不存在、為目錄、無法解碼或參數型別/空值不符）, `OutOfRange`（`cover_thumbnail_max_dim` 超出 `32..512`）, `OperationFailed`（檔案系統讀取或雜湊失敗）, `DatabaseError`

---

#### `ImportTrack`
執行音訊檔案匯入管線，完成中繼資料抽取、CAS 儲存、聲學特徵計算、資料庫實體建立，以及可選的內嵌標籤／封面／歌詞擷取。

**匯入處理流程**
1. 讀取音訊來源檔案，抽取中繼資料標籤、內嵌封面（僅於 `import_embedded_cover` 為 `true` 時抽取並寫入 CAS/DB），以及（當 `import_embedded_lyrics` 為 `true` 時）內嵌歌詞 tag（支援 `lyrics`、`unsyncedlyrics`、`syncedlyrics` 及帶語系後綴的 ID3v2 tag 如 `lyrics-eng`、`lyrics-jpn`）。
2. 計算檔案 SHA-256 雜湊，將檔案寫入 CAS 物件庫目錄，並自動記錄 `Source_Data` 來源追蹤。
3. 解碼音訊計算 PCM SHA-256 雜湊與聲學規格（取樣率、聲道數、長度、響度）。
4. 在單一交易內建立 `Asset` 與 `Audio` 記錄，依各 `import_embedded_*` 布林旗標決定是否採用內嵌曲名、查重或建立 `Artist` 與 `Album`、寫入錄製日期、建立 `Track` 實體並綁定關聯與封面。
5. 主交易完成後，若啟用 `import_embedded_lyrics` 且有內嵌歌詞，以**非阻斷**方式依序呼叫 `TextService` 自動偵測 `lrc` / `txt` 格式、正規化換行並綁定至新 `Track`（歌詞寫入失敗絕不影響音軌匯入）；結果列於 `data.imported_texts`。

> **給 UI 的使用說明 (Pre-import Probe, Per-Field Toggles & Post-import Undo)**
> - **匯入前探測與欄位開關**：UI 應先呼叫 `ProbeTrackMetadata` 取得各欄位預覽，再依使用者勾選結果傳入對應的 `import_embedded_*` 旗標（全部預設 `true`；例如單曲 `ALBUM` 與歌名重複時可傳 `"import_embedded_album": false` 避免建立專輯）。
> - **封面與 CAS 零污染保證**：當 `import_embedded_cover` 為 `false` 時，Core 不會擷取封面，也不會在 CAS 寫入圖片檔或在 `Asset` / `Image` 建立孤兒記錄。
> - **同目錄 `.lrc` sidecar 檔案責任歸屬**：Core **刻意不掃描**音訊檔同目錄下的 `.lrc` 檔案（考量沙盒檔案存取權限、Big5/Shift-JIS 編碼確認與使用者交互）。同目錄 `.lrc` 請由 UI 掃描並轉為 UTF-8 後，讓使用者預覽確認再呼叫 `text.save`。
> - **事後通知與一鍵撤銷**：匯入完成後檢查 `data.imported_texts`；若非空，UI 可提示「已自動匯入內嵌歌詞」，若使用者不願保留，直接針對該 `text_hash` 呼叫 `text.unlink` 即可解除關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `source_path` | `string` | 是 | 本機音訊檔案絕對路徑（最大長度 4096）。 |
| `source_type` | `string` | 否 | 來源類型標記（如 `"cd_rip"`, `"digital_download"`；最大長度 512，不可為 `null`）。 |
| `note` | `string` | 否 | 匯入來源備註（不可為 `null`）。 |
| `import_embedded_title` | `boolean` | 否 | 是否採用內嵌 `title` 標籤（預設 `true`；為 `false` 時一律退回檔名 stem，不可為 `null`）。 |
| `import_embedded_artist` | `boolean` | 否 | 是否自動建立／關聯內嵌 `artist` / `raw_artists`（預設 `true`；0-based `position`，不可為 `null`）。 |
| `import_embedded_album` | `boolean` | 否 | 是否自動建立／關聯內嵌 `album`（預設 `true`；不可為 `null`）。 |
| `import_embedded_date` | `boolean` | 否 | 是否寫入內嵌 `date` 解析之錄製年月日（預設 `true`；不可為 `null`）。 |
| `import_embedded_track_number` | `boolean` | 否 | 是否採用內嵌 `track` 曲序寫入 `Track_Album.position`（預設 `true`；不可為 `null`）。 |
| `import_embedded_cover` | `boolean` | 否 | 是否抽取並關聯內嵌封面圖片（預設 `true`；為 `false` 時不寫入 CAS/DB，不可為 `null`）。 |
| `import_embedded_lyrics` | `boolean` | 否 | 是否自動匯入音訊檔內嵌歌詞 tag（預設 `true`；不可為 `null`）。 |
| `title_override` | `string` | 否 | 覆寫曲目標題（非空白單行字串，最大長度 512，不可為 `null`）。 |
| `album_override` | `string` | 否 | 覆寫專輯標題並查重或建立 `Album`（非空白單行字串，最大長度 512，不可為 `null`）。 |
| `work_override` | `string` | 否 | 覆寫作品標題並查重或建立 `Work`（非空白單行字串，最大長度 512，不可為 `null`）。 |
| `track_number_override` | `integer` | 否 | 覆寫專輯曲序（整數 `>= 1`，不可為 `null`）。 |
| `artists_override` | `array<object>` | 否 | 覆寫曲目演出者名單（上限 128 筆）；每筆須互斥指定 `artist_id`（UUID）或 `name`（非空白字串 ≤ 512），選填 `role`（預設 `"main"`）與 `position`（整數 `>= 0`，不可為 `null`）。 |
| `aliases_to_record` | `array<object>` | 否 | 於匯入交易內記錄的藝人別名（上限 128 筆）；每筆須提供 `alias_name`、互斥指定 `artist_id`（UUID）或 `canonical_artist_name`，選填 `source`（預設 `"import"`；允許 `manual`, `merge`, `llm_confirmed`, `import`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "track_id": "7b8a1c9e-2d3f-4e5a-8b1c-9d0e1f2a3b4c",
    "pcm_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
    "title": "Nocturne in E-flat major, Op. 9, No. 2",
    "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "artist_ids": ["3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d"],
    "album_id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0",
    "work_id": "9a8b7c6d-5e4f-4321-890a-bcdef1234567",
    "cover_image_hash": "b2c3d4e5f6a17890123456789abcdef0123456789abcdef0123456789abcdef1",
    "imported_texts": [
      {
        "text_hash": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
        "file_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "language": "jpn",
        "encoding": "utf-8",
        "format": "lrc",
        "role": "lyrics"
      }
    ]
  }
}
```

**回應欄位補充**：
- `artist_ids` (`string[]`, 選填)：本次匯入實際關聯之全部演出者 UUID 清單（依角色權重與順序排列；無關聯演出者時省略此欄位）。
- `work_id` (`string`, 選填)：透過 `work_override` 建立或比對關聯之音樂作品 UUID（未關聯作品時省略此欄位，不回傳 `null`）。

**常見 Error Types**：`MissingParameter`, `InvalidValue`（檔案不存在、參數型別/空值不符或格式無法解碼）, `OutOfRange`（`track_number_override < 1`、`position < 0` 或陣列超過筆數上限）, `ArtistNotFound`, `Conflict`（演出者名稱或別名對應至多位既有藝人造成歧義）, `OperationFailed`, `DatabaseError`

---

### 3.2 Artist & Album 演出者與專輯領域

#### `CreateArtist`
建立演出者實體。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `name` | `string` | 是 | 演出者名稱（單行字串，上限 `512` bytes，不可為純空白）。 |
| `musicbrainz_id` | `string` | 否 | MusicBrainz Artist ID（單行字串，上限 `512` bytes，不可為 `null` 或純空白）。 |
| `ytm_id` | `string` | 否 | YouTube Music Channel ID（單行字串，上限 `512` bytes，不可為 `null` 或純空白）。 |
| `spotify_id` | `string` | 否 | Spotify Artist ID（單行字串，上限 `512` bytes，不可為 `null` 或純空白）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "name": "Frédéric Chopin"
  },
  "message": "Create Artist success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `DatabaseError`

---

#### `UpdateArtist`
更新演出者資訊。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 演出者 UUID。 |
| 其餘欄位 | - | 否 | 同 `CreateArtist`（至少提供一項欲更新欄位；所有選填欄位皆不可為 `null`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d"
  },
  "message": "Update Artist success."
}
```

**常見 Error Types**：`MissingParameter`, `ArtistNotFound`, `InvalidValue`, `DatabaseError`

---

#### `GetArtist`
依 UUID 取得演出者詳細資訊。

**Request 參數**：`id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "name": "Frédéric Chopin",
    "musicbrainz_id": null,
    "ytm_id": null,
    "spotify_id": null,
    "created_at": "2026-09-01 10:00:00",
    "updated_at": "2026-09-01 10:00:00"
  }
}
```

**常見 Error Types**：`ArtistNotFound`, `InvalidValue`

---

#### `ListArtists`
分頁查詢演出者清單。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
        "name": "Frédéric Chopin"
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `GetArtistsByName`
依名稱精確搜尋演出者。

**Request 參數**：`name` (`string`, 必填，單行非空白字串、上限 512 bytes；查詢前會自動裁切前後 Unicode 空白)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
      "name": "Frédéric Chopin"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `DatabaseError`

---

#### `GetArtistTracks`
依演出者 UUID 取得該演出者關聯之所有曲目清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `artist_id` | `string` | 是 | 演出者 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
      "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "title": "Winter Wind"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `ArtistNotFound`, `DatabaseError`

---

#### `GetArtistAlbums`
依演出者 UUID 取得該演出者關聯之所有專輯清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `artist_id` | `string` | 是 | 演出者 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0",
      "title": "Chopin: Complete Nocturnes",
      "release_year": 2020
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `ArtistNotFound`, `DatabaseError`

---

#### `DeleteArtist`
刪除指定演出者實體及其關聯（保留曲目與音訊 CAS 檔案）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` 或 `artist_id` | `string` | 是 | 演出者 UUID（支援 `id` 或 `artist_id`；若兩者同時提供但值不一致將回傳 `InvalidValue`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "b1c2d3e4-f5a6-4b7c-8d9e-0f1a2b3c4d5e"
  },
  "message": "Delete Artist success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `ArtistNotFound`, `DatabaseError`

---

#### `artist.list_aliases`
查詢演出者別名清單（可選依 `artist_id` 過濾）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `artist_id` | `string` | 否 | 演出者 UUID（不可為 `null`；若指定不存在的 `artist_id` 回傳 `404 ArtistNotFound`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "aliases": [
      {
        "id": "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d",
        "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
        "artist_name": "YOASOBI",
        "alias_name": "ヨアソビ",
        "alias_normalized": "ヨアソビ",
        "source": "manual",
        "created_at": "2026-12-23 08:00:00"
      }
    ]
  }
}
```

**常見 Error Types**：`InvalidValue`, `ArtistNotFound`, `DatabaseError`

---

#### `artist.add_alias`
為指定演出者新增別名，並於同一交易內更新所屬演出者之 `Entity.updated_at`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `artist_id` | `string` | 是 | 演出者 UUID。 |
| `alias_name` | `string` | 是 | 別名字串（非空白單行字串，上限 `512` bytes；正規化後不得與該演出者主名相同，否則回傳 `400 InvalidValue`）。 |
| `source` | `string` | 否 | 別名來源列舉：`manual`（預設）、`merge`、`llm_confirmed`、`import`（不可為 `null`）。 |

**規則**：
- 同一演出者不得重複新增相同正規化別名（複合鍵 `UNIQUE(artist_id, alias_normalized)`），重複時回傳 `409 Conflict`。
- 不同演出者允許共用相同正規化別名。

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d",
    "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "artist_name": "YOASOBI",
    "alias_name": "ヨアソビ",
    "alias_normalized": "ヨアソビ",
    "source": "manual",
    "created_at": "2026-12-23 08:00:00"
  },
  "message": "Add Artist_Alias success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `ArtistNotFound`, `Conflict`, `DatabaseError`

---

#### `artist.remove_alias`
於單一交易內刪除指定演出者別名，並更新所屬演出者之 `Entity.updated_at`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `alias_id` | `string` | 是 | 別名 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "alias_id": "a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d"
  },
  "message": "Remove Artist_Alias success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `NotFound`, `DatabaseError`

---

#### `artist.resolve_name`
依 Unicode NFC、大小寫折疊與空白折疊正規化規則解析演出者名稱，同時比對主名（`Artist.name`）與別名（`Artist_Alias.alias_normalized`）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `name` | `string` | 是 | 待解析名稱（非空白單行字串，上限 `512` bytes）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "normalized": "ヨアソビ",
    "matches": [
      {
        "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
        "name": "YOASOBI",
        "matched_via": "alias",
        "alias_name": "ヨアソビ"
      }
    ]
  }
}
```
- `matches` 為空陣列表示無命中、1 筆表示唯一命中、`>= 2` 筆表示歧義；`matched_via` 為 `"canonical"` 或 `"alias"`（僅 `"alias"` 時包含 `alias_name`）。

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `DatabaseError`

---

#### `artist.preview_merge`
唯讀預覽將多個來源演出者合併至目標演出者之影響範圍，絕不寫入資料庫。所有涉及多演出者合併與衝突解決的 API 均遵循角色優先級權重：`main > featured > remixer > producer > conductor > performer > engineer`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `target_artist_id` | `string` | 是 | 目標演出者 UUID。 |
| `source_artist_ids` | `array<string>` | 是 | 來源演出者 UUID 陣列（1 ~ `128` 筆；不可為空且不可包含 `target_artist_id`）。 |
| `record_source_names_as_aliases` | `boolean` | 否 | 是否將來源演出者主名列入 `aliases_to_add`（預設 `true`，不可為 `null`；與 `artist.merge` 行為完全一致）。 |
| `prefer_target_role_on_conflict` | `boolean` | 否 | 目標與來源同處於同一曲目時，是否優先保留目標角色與順位（預設 `true`，不可為 `null`）。為 `false` 時依角色優先級權重（同權重取較小 `position`）決定勝出結果。 |

**衝突回報規則**：
- `role_conflicts` 依 `(track_id ASC, source_artist_id ASC)` 排序。
- 當目標與來源之角色不同時一律回報；當 `prefer_target_role_on_conflict` 為 `false` 且同角色下來源具有更佳 `position`（非 `null` 優於 `null`，較小值優先）時，亦會回報為衝突並於項目中附帶選填欄位 `target_position`、`source_position`、`resolved_position`。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "migrated_track_count": 3,
    "role_conflicts": [
      {
        "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
        "target_role": "featured",
        "source_artist_id": "11111111-2222-4333-8444-555555555555",
        "source_role": "main",
        "resolved_role": "featured",
        "target_position": 1,
        "source_position": 0,
        "resolved_position": 1
      }
    ],
    "merged_image_count": 1,
    "merged_tag_count": 2,
    "merged_text_count": 0,
    "aliases_to_add": ["Existing Source Alias", "Source Artist Name"]
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `ArtistNotFound`, `DatabaseError`

---

#### `artist.merge`
於單一原子交易內將多個來源演出者合併至目標演出者：
1. 遷移 `Track_Artist`（預設保留目標角色與順位；當 `prefer_target_role_on_conflict: false` 時依角色優先級權重與較小 `position` 更新）。
2. 合併附屬資產：對目標尚未持有的圖片與文本雜湊，跨來源依確定性角色優先級（`Entity_Images`：`artist_avatar > artist_banner > artist_logo > front > ...`；`Entity_Text`：`biography > description > liner_notes > credits > lyrics > ...`）選出最高優先角色寫入目標；`Entity_Tag` 則以 `INSERT OR IGNORE` 合併。
3. 轉移來源別名，並於 `record_source_names_as_aliases: true` 時將來源主名記錄為 `'merge'` 別名（自動排除與目標主名或既有別名正規化重複者）。
4. 刪除來源 `Artist` 與 `Entity`，最後更新目標與受影響曲目之 `Entity.updated_at`。

**Request 參數**：同 `artist.preview_merge`。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "target_artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "merged_source_artist_ids": [
      "11111111-2222-4333-8444-555555555555"
    ],
    "migrated_track_count": 3,
    "merged_image_count": 1,
    "merged_tag_count": 2,
    "merged_text_count": 0,
    "aliases_added": ["Existing Source Alias", "Source Artist Name"]
  }
}
```
- `aliases_added` (`string[]`)：本次合併實際新增寫入 `Artist_Alias` 之別名字串陣列（非整數計數）。

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `ArtistNotFound`, `DatabaseError`

---

#### `artist.split`
於單一原子交易內將複合演出者之受影響曲目改掛至多個目標演出者。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `source_artist_id` | `string` | 是 | 欲拆分之來源演出者 UUID。 |
| `targets` | `array<object>` | 是 | 目標演出者清單（1 ~ `128` 筆）；每筆須互斥提供 `artist_id`（UUID）或 `name`（非空白單行字串 ≤ `512`），選填 `role`（省略時繼承來源於該曲目之角色）與 `position`（整數 `>= 0`，不可為 `null`，省略時繼承來源順位）。任何解析至 `source_artist_id` 自身的目標均回傳 `400 InvalidValue`。 |
| `aliases_to_record` | `array<object>` | 否 | 同步登錄之別名清單（上限 `128` 筆）；每筆必填 `alias_name`（非空白單行字串 ≤ `512`），互斥提供 `artist_id` 或 `canonical_artist_name`，選填 `source`（預設 `"manual"`；與 `ImportTrack` 預設 `"import"` 不同）。若 `alias_name` 正規化後與目標主名相同（自我別名），回傳 `400 InvalidValue` 並完整回滾。 |
| `delete_source_if_empty` | `boolean` | 否 | 拆分後若來源演出者於 `Track_Artist`、`Artist_Alias`、`Entity_Images`、`Entity_Tag`、`Entity_Text` 全部 5 張參照表皆無任何剩餘關聯，則刪除來源 `Artist` 與 `Entity`（預設 `true`，不可為 `null`）。 |
| `track_ids` | `array<string>` | 否 | 僅拆分指定曲目 UUID 清單（1 ~ `1000` 筆；傳入空陣列 `[]` 回傳 `400 InvalidValue`）。 |

**零匹配（Zero-Match）行為**：
- 若沒有任何曲目命中 `source_artist_id`（或指定的 `track_ids` 過濾條件），將提早回傳 `affected_track_count: 0`、`source_deleted: false`：不會建立新的目標演出者（避免孤兒實體）且略過 `delete_source_if_empty`，但仍會先驗證所有 `aliases_to_record` 目標（不存在回傳 `404 ArtistNotFound`，歧義回傳 `409 Conflict`），並將指向既有演出者的有效別名實際寫入 `Artist_Alias`。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "source_artist_id": "11111111-2222-4333-8444-555555555555",
    "source_deleted": true,
    "affected_track_count": 2,
    "target_artist_ids": [
      "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
      "9a8b7c6d-5e4f-4321-8765-43210fedcba9"
    ],
    "aliases_added": ["Alias A"]
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `ArtistNotFound`, `TrackNotFound`, `Conflict`（`targets[].name` 命中多個主名或共用別名演出者，或 `aliases_to_record[].canonical_artist_name` 命中多個主名演出者）, `DatabaseError`

---

#### `CreateAlbum`
建立專輯實體。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `title` | `string` | 是 | 專輯標題。 |
| `release_year` | `integer` | 否 | 發行年份（1 ~ 9999）。 |
| `release_month` | `integer` | 否 | 發行月份（1 ~ 12）。 |
| `release_day` | `integer` | 否 | 發行日期（1 ~ 31）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0",
    "title": "Chopin: Complete Nocturnes"
  },
  "message": "Create Album success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `DatabaseError`

---

#### `UpdateAlbum`
更新專輯資料。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 專輯 UUID。 |
| 其餘欄位 | - | 否 | 同 `CreateAlbum`（至少提供一項欲更新欄位）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0"
  },
  "message": "Update Album success."
}
```

**常見 Error Types**：`AlbumNotFound`, `InvalidValue`, `DatabaseError`

---

#### `GetAlbum`
依 UUID 取得專輯詳細資訊。

**Request 參數**：`id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0",
    "title": "Chopin: Complete Nocturnes",
    "release_year": 2020,
    "release_month": 10,
    "release_day": 15,
    "created_at": "2026-09-01 10:00:00",
    "updated_at": "2026-09-01 10:00:00"
  }
}
```

**常見 Error Types**：`AlbumNotFound`, `InvalidValue`

---

#### `ListAlbums`
分頁查詢專輯清單。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0",
        "title": "Chopin: Complete Nocturnes"
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `GetAlbumsByTitle`
依標題搜尋專輯。

**Request 參數**：`title` (`string`, 必填)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0",
      "title": "Chopin: Complete Nocturnes"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `GetAlbumTracks`
依專輯 UUID 取得該專輯收錄之曲目清單（依曲目位置排序）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `album_id` | `string` | 是 | 專輯 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
      "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "title": "Nocturne in E-flat major, Op. 9, No. 2"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `AlbumNotFound`, `DatabaseError`

---

#### `DeleteAlbum`
刪除指定專輯實體及其曲目關聯（保留曲目與音訊 CAS 檔案）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` 或 `album_id` | `string` | 是 | 專輯 UUID（支援 `id` 或 `album_id`；若兩者同時提供但值不一致將回傳 `InvalidValue`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "f1e2d3c4-b5a6-9870-1234-56789abcdef0"
  },
  "message": "Delete Album success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `AlbumNotFound`, `DatabaseError`

---

### 3.3 Work 音樂作品領域

Work 代表樂理層面的音樂創作（如《第五號交響曲》），可被多個錄音版本 Track 引用。

#### `CreateWork`
建立音樂作品實體。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `title` | `string` | 是 | 作品標題。 |
| `composition_start_year` | `integer` | 否 | 創作起始年（1 ~ 9999）。 |
| `composition_end_year` | `integer` | 否 | 創作結束年（1 ~ 9999）。需滿足 `start_year <= end_year`。 |
| `composition_date_text` | `string` | 否 | 創作日期備註文字。 |
| `iswc` | `string` | 否 | 國際標準音樂作品代碼 (ISWC)，具唯一性約束。 |
| `musicbrainz_id` | `string` | 否 | MusicBrainz Work ID。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "9b1c2d3e-4f5a-6b7c-8d9e-0f1a2b3c4d5e",
    "title": "Nocturne in E-flat major, Op. 9, No. 2",
    "composition_start_year": 1830,
    "composition_end_year": 1832,
    "composition_date_text": "1830–1832",
    "iswc": "T-043.208.544-7",
    "musicbrainz_id": null
  },
  "message": "Create Work success."
}
```

**常見 Error Types**：`MissingParameter`, `OutOfRange`（起訖年順序錯誤）, `Conflict`（ISWC 已存在）, `DatabaseError`

---

#### `UpdateWork`
更新音樂作品資訊。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 作品 UUID。 |
| 其餘欄位 | - | 否 | 同 `CreateWork`（若僅更新單一年份，將與現存年份校驗起訖順序）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "9b1c2d3e-4f5a-6b7c-8d9e-0f1a2b3c4d5e"
  },
  "message": "Update Work success."
}
```

**常見 Error Types**：`WorkNotFound`, `OutOfRange`, `Conflict`, `DatabaseError`

---

#### `GetWork`
依 UUID 取得作品詳細資訊。

**Request 參數**：`id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "9b1c2d3e-4f5a-6b7c-8d9e-0f1a2b3c4d5e",
    "title": "Nocturne in E-flat major, Op. 9, No. 2",
    "composition_start_year": 1830,
    "composition_end_year": 1832,
    "composition_date_text": "1830–1832",
    "iswc": "T-043.208.544-7",
    "musicbrainz_id": null,
    "created_at": "2026-09-01 10:00:00",
    "updated_at": "2026-09-01 10:00:00"
  }
}
```

**常見 Error Types**：`WorkNotFound`, `InvalidValue`

---

#### `ListWorks`
分頁查詢音樂作品清單。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "9b1c2d3e-4f5a-6b7c-8d9e-0f1a2b3c4d5e",
        "title": "Nocturne in E-flat major, Op. 9, No. 2"
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `GetWorksByTitle`
依標題搜尋音樂作品。

**Request 參數**：`title` (`string`, 必填)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "9b1c2d3e-4f5a-6b7c-8d9e-0f1a2b3c4d5e",
      "title": "Nocturne in E-flat major, Op. 9, No. 2"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `DeleteWork`
刪除指定音樂作品實體及其標籤關聯（保留曲目與音訊 CAS 檔案，並將關聯曲目之 `work_id` 設為 `NULL`）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` 或 `work_id` | `string` | 是 | 作品 UUID（支援 `id` 或 `work_id`；若兩者同時提供但值不一致將回傳 `InvalidValue`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "9b1c2d3e-4f5a-6b7c-8d9e-0f1a2b3c4d5e"
  },
  "message": "Delete Work success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `WorkNotFound`, `DatabaseError`

---

### 3.4 Playlist & Playlist-Track 播放清單領域

#### `CreatePlaylist`
建立播放清單實體。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `title` | `string` | 是 | 播放清單標題。 |
| `description` | `string` | 否 | 播放清單說明文字。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f",
    "title": "Piano Classics",
    "description": "Essential classical piano recordings"
  },
  "message": "Create Playlist success."
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `UpdatePlaylist`
更新播放清單標題或說明。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 播放清單 UUID。 |
| `title` | `string` | 否 | 新標題。 |
| `description` | `string` | 否 | 新說明文字。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f"
  },
  "message": "Update Playlist success."
}
```

**常見 Error Types**：`PlaylistNotFound`, `InvalidValue`, `DatabaseError`

---

#### `GetPlaylist`
依 UUID 取得播放清單中繼資料。

**Request 參數**：`id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f",
    "title": "Piano Classics",
    "description": "Essential classical piano recordings",
    "created_at": "2026-09-01 10:00:00",
    "updated_at": "2026-09-01 10:00:00"
  }
}
```

**常見 Error Types**：`PlaylistNotFound`, `InvalidValue`

---

#### `ListPlaylists`
分頁查詢播放清單列表。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f",
        "title": "Piano Classics"
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `GetPlaylistsByTitle`
依標題搜尋播放清單。

**Request 參數**：`title` (`string`, 必填)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f",
      "title": "Piano Classics"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `DeletePlaylist`
刪除指定播放清單實體及其曲目關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` 或 `playlist_id` | `string` | 是 | 播放清單 UUID（支援 `id` 或 `playlist_id`；若兩者同時提供但值不一致將回傳 `InvalidValue`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f"
  },
  "message": "Delete Playlist success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `PlaylistNotFound`, `DatabaseError`

---

#### `AddPlaylistTrack`
新增曲目至播放清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `playlist_id` | `string` | 是 | 播放清單 UUID。 |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `position` | `integer` | 否 | 插入位置序號（從 0 起算）。若未提供則附加於清單末端。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "message": "Add PlaylistTrack success."
}
```

**常見 Error Types**：`PlaylistNotFound`, `TrackNotFound`, `DatabaseError`

---

#### `RemovePlaylistTrack`
從播放清單移除指定曲目。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `playlist_id` | `string` | 是 | 播放清單 UUID。 |
| `track_id` | `string` | 是 | 曲目 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "message": "Remove PlaylistTrack success."
}
```

**常見 Error Types**：`RelationNotFound`, `DatabaseError`

---

#### `GetPlaylistTracks`
取得播放清單中所有曲目的 UUID 陣列。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `playlist_id` 或 `id` | `string` | 是 | 播放清單 UUID（支援 `playlist_id` 或 `id`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "7b8a1c9e-2d3f-4e5a-8b1c-9d0e1f2a3b4c"
  ]
}
```

**常見 Error Types**：`MissingParameter`, `PlaylistNotFound`

---

#### `ReorderPlaylistTracks`
於單一交易內原子化重新排序播放清單中的曲目順序。

> **UI 實作指引 (Index 語意與 Flutter `ReorderableListView`)**  
> `old_index` 與 `new_index` 皆為 **0-based 目標索引**，合法區間為 `[0, count - 1]`（例如對 `[A, B, C]` 將 `0` 移至 `2` 會得到 `[B, C, A]`）。  
> Flutter 的 `ReorderableListView.onReorder(oldIndex, newIndex)` 在向下拖曳時會傳入移除前之索引（可能等於 `count`），呼叫端**必須**先執行 `if (oldIndex < newIndex) newIndex -= 1;` 再呼叫本指令，否則 `new_index >= count` 將被拒絕並回傳 `400 OutOfRange`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `playlist_id` | `string` | 是 | 播放清單 UUID。 |
| `old_index` | `integer` | 是 | 原始位置索引（`>= 0` 且 `< count`）。 |
| `new_index` | `integer` | 是 | 目標位置索引（`>= 0` 且 `< count`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "playlist_id": "1c2d3e4f-5a6b-7c8d-9e0f-1a2b3c4d5e6f",
    "track_ids": [
      "7b8a1c9e-2d3f-4e5a-8b1c-9d0e1f2a3b4c",
      "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b"
    ]
  },
  "message": "Reorder PlaylistTracks success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `PlaylistNotFound`, `OutOfRange`, `DatabaseError`

---

### 3.5 Asset & CAS 檔案資產領域

Asset 代表實體二進位檔案（如 `.flac`, `.mp3`, `.jpg`）。CAS 存放路徑結構為：  
`<storage_root>/objects/{hash[0..1]}/{hash[2..3]}/{hash[4..]}.{ext}`

#### `CreateAsset`
登記實體檔案資產。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `file_hash` | `string` | 是 | 64 字元 SHA-256 檔案雜湊值。 |
| `pcm_hash` | `string` | 否 | 聲學實體 PCM 雜湊值。若提供，系統將於同一筆交易中建立 `Audio_Asset` 關聯。 |
| `mime_type` | `string` | 否 | MIME 類型（例如 `"audio/flac"`, `"image/jpeg"`）。 |
| `asset_type` | `string` | 否 | 資產類別（例如 `"audio"`, `"image"`）。 |
| `file_size` | `integer` | 否 | 檔案大小（位元組）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0"
  },
  "message": "Create Asset success."
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `UpdateAsset`
更新檔案資產中繼資料。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `file_hash` | `string` | 是 | 檔案雜湊值。 |
| `mime_type` | `string` | 否 | 新 MIME 類型。 |
| `asset_type` | `string` | 否 | 新資產類別。 |
| `file_size` | `integer` | 否 | 新檔案大小。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "file_hash": "a1b2c3d4e5f6..."
  },
  "message": "Update Asset success."
}
```

**常見 Error Types**：`InvalidValue`, `DatabaseError`

---

#### `GetAsset`
依檔案雜湊取得資產詳細資訊（含跨表參照計數 `reference_count`）。

**Request 參數**：`file_hash` (`string`, 必填)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
    "mime_type": "audio/flac",
    "asset_type": "audio",
    "file_size": 52428800,
    "created_at": "2026-09-01 10:00:00",
    "reference_count": 1
  }
}
```

**Response 欄位說明**

| 欄位 | 型別 | 說明 |
| :--- | :--- | :--- |
| `file_hash` | `string` | 實體檔案的 SHA-256 雜湊值。 |
| `mime_type` | `string` | 檔案 MIME 類型（例如 `audio/flac`、`image/jpeg`、`text/plain`）。 |
| `asset_type` | `string` | 資產分類（例如 `audio`、`image`、`text`）。 |
| `file_size` | `integer` | 實體檔案位元組大小。 |
| `created_at` | `string` | 資產寫入時間戳（UTC `YYYY-MM-DD HH:MM:SS`）。 |
| `reference_count` | `integer` | 該 `file_hash` 於 `Audio_Asset`、`Image`、`Text` 三張表中的總參照次數；未受任何資料表參照之孤兒資產回傳 `0`。 |

**常見 Error Types**：`AssetNotFound`, `InvalidValue`

---

#### `ListAssets`
分頁查詢實體資產列表（依 `file_hash ASC` 排序，每筆皆包含跨表參照計數 `reference_count`）。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`；`search` 會對 `asset_type` 與 `mime_type` 執行模糊比對）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
        "mime_type": "audio/flac",
        "asset_type": "audio",
        "file_size": 52428800,
        "created_at": "2026-09-01 10:00:00",
        "reference_count": 2
      },
      {
        "file_hash": "f0e1d2c3b4a5968778695a4b3c2d1e0f0123456789abcdef0123456789abcdef",
        "mime_type": "image/jpeg",
        "asset_type": "image",
        "file_size": 102400,
        "created_at": "2026-09-01 10:05:00",
        "reference_count": 0
      }
    ],
    "total": 2,
    "offset": 0,
    "limit": 50
  }
}
```

**Response 欄位說明**
- `items[]`：每個元素結構與 `GetAsset` 回傳相同，其中 `reference_count` 為該 `Asset.file_hash` 在 `Audio_Asset`、`Image`、`Text` 三張表中的參照總數（孤兒資產為 `0`）。
- `total`、`offset`、`limit`：通用分頁中繼資訊。

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `IngestAsset`
將本機檔案直接匯入 CAS 儲存庫並解析中繼資料。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `source_path` | `string` | 是 | 本機檔案絕對路徑。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "asset": {
      "file_hash": "a1b2c3d4e5f6...",
      "mime_type": "audio/flac",
      "asset_type": "audio",
      "file_size": 52428800,
      "created_at": "2026-09-01 10:00:00",
      "reference_count": 1
    },
    "audio": {
      "pcm_hash": "e3b0c442...",
      "duration": 248.52,
      "sample_rate": 96000,
      "channels": 2
    },
    "already_existed": false,
    "cover_file_hash": "b2c3d4e5...",
    "cover_image_hash": "c3d4e5f6..."
  }
}
```

- `already_existed` (`boolean`)：若該實體檔案已存在於資料庫／CAS 中而走查重複用路徑（未重新寫入 `Source_Data` 來源記錄），則回傳 `true`；全新匯入則回傳 `false`。

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `OperationFailed`, `DatabaseError`

---

#### `GetResourcePath`
解析音訊資產在本機儲存庫中的絕對檔案路徑。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 條件必填 | 曲目 UUID（與 `pcm_hash`、`file_hash` 三選一）。 |
| `pcm_hash` | `string` | 條件必填 | 聲學實體 PCM 雜湊值。 |
| `file_hash` | `string` | 條件必填 | 實體檔案 SHA-256 雜湊值。 |
| `preferred_format` | `string` | 否 | 偏好副檔名/格式（例如 `"FLAC"`, `"MP3"`，支援別名 `format`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "path": "/home/ryan/Music/Storage/objects/a1/b2/c3d4e5f67890.flac",
    "mime_type": "audio/flac"
  }
}
```

**常見 Error Types**：`MissingParameter`, `TrackNotFound`, `AudioNotFound`, `AssetNotFound`

---

### 3.6 Audio 聲學實體領域

Audio 代表解碼後的 Raw PCM 聲學特徵。多版本管理採用單層星狀拓撲（Single-Level Star Topology）：所有次要錄音版本的 `parent_hash` 均直接指向 Master 版本。若 Master 記錄被刪除，次要版本的 `parent_hash` 自動設為 `NULL`。

#### `CreateAudio`
建立聲學實體記錄。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `pcm_hash` | `string` | 是 | 64 字元 SHA-256 PCM 雜湊值。 |
| `parent_hash` | `string` | 否 | 指向 Master 版本之 PCM 雜湊值。 |
| `quality_score` | `integer` | 否 | 音質評分（0 ~ 100）。 |
| `bit_depth` | `integer` | 否 | 位元深度（如 16, 24）。 |
| `sample_rate` | `integer` | 否 | 取樣頻率（Hz，如 44100, 96000）。 |
| `channels` | `integer` | 否 | 聲道數（如 1, 2）。 |
| `duration` | `number` | 否 | 長度（秒，浮點數）。 |
| `integrated_loudness` | `number` | 否 | 綜合響度（LUFS，浮點數）。 |
| `true_peak` | `number` | 否 | 真峰值（dBTP，浮點數）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  },
  "message": "Create Audio success."
}
```

**常見 Error Types**：`MissingParameter`, `DatabaseError`

---

#### `UpdateAudio`
更新聲學實體屬性（`pcm_hash` 與 `parent_hash` 會先去除前後空白）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `pcm_hash` | `string` | 是 | 聲學實體 PCM 雜湊值。 |
| 其餘欄位 | - | 否 | 同 `CreateAudio`（至少提供一項欲更新欄位；將 `parent_hash` 設為 `""` 可自家族分離為獨立根節點）。 |

**衝突防護（`409 Conflict`）**
- 違反單層星狀拓撲（自我指向、父節點已是子版本、目標已擁有子版本）或 `CHECK` 約束失敗。
- 將 `parent_hash` 變更為另一個非空根節點時，若目標 `Audio` 已屬於其他家族（原有非空且不同的 `parent_hash`），會拒絕跨家族劫持並要求先分離。
- 將 `parent_hash` 變更為另一個非空根節點時，若目標 `Audio` 目前正被任何 `Track` 參照，會拒絕將其掛載為衍生子版本。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "pcm_hash": "e3b0c442..."
  },
  "message": "Update Audio success."
}
```

**常見 Error Types**：`InvalidValue`, `AudioNotFound`, `Conflict`, `DatabaseError`

---

#### `GetAudio`
取得聲學實體詳細資訊，回應包含所有關聯檔案的 `assets` 陣列。

**Request 參數**：`pcm_hash` (`string`, 必填)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "parent_hash": null,
    "quality_score": 96,
    "bit_depth": 24,
    "sample_rate": 96000,
    "channels": 2,
    "duration": 248.52,
    "integrated_loudness": -14.2,
    "true_peak": -0.8,
    "assets": [
      {
        "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
        "mime_type": "audio/flac",
        "asset_type": "audio",
        "file_size": 52428800,
        "created_at": "2026-09-01 10:00:00",
        "reference_count": 1
      }
    ]
  }
}
```

**常見 Error Types**：`AudioNotFound`, `InvalidValue`

---

#### `ListAudio`
分頁查詢聲學實體清單。

**Request 參數**：通用分頁參數（`offset`, `limit`, `search`）。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "pcm_hash": "e3b0c442...",
        "sample_rate": 96000,
        "quality_score": 96
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`OutOfRange`, `DatabaseError`

---

#### `GetAudioVersions`
取得星狀拓撲（Single-Level Star Topology）下的完整音訊版本家族，回傳陣列依 Master 版本優先（`parent_hash` 為空），其後依序為衍生版本，且每筆均已載入關聯的 `assets` 陣列。

**Request 參數（嚴格互斥二選一）**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `pcm_hash` | `string` | 條件必填 | 聲學實體 PCM 雜湊值（不可全空白；**與 `track_id` 嚴格互斥**，不可同時傳入或皆不傳）。 |
| `track_id` | `string` | 條件必填 | 曲目 UUID（自動解析該曲目綁定之 `pcm_hash`；**與 `pcm_hash` 嚴格互斥**）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "parent_hash": "",
      "quality_score": 96,
      "bit_depth": 24,
      "sample_rate": 96000,
      "channels": 2,
      "duration": 248.52,
      "assets": [
        {
          "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
          "mime_type": "audio/flac",
          "asset_type": "audio",
          "file_size": 52428800
        }
      ]
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `TrackNotFound`, `AudioNotFound`, `DatabaseError`

---

### 3.7 Track-Artist & Track-Album 曲目關聯領域

管理曲目與演出者（`Track_Artist`）以及曲目與專輯（`Track_Album`）之間的多對多關聯關係。

#### `AddTrackArtist`
建立曲目與演出者之關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `artist_id` | `string` | 是 | 演出者 UUID。 |
| `role` | `string` | 是 | 角色列舉值：`main`, `featured`, `remixer`, `producer`, `conductor`, `performer`, `engineer`。 |
| `position` | `integer` | 否 | 演出名單排序序號（0-based 整數 `>= 0`，不可為 `null`）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "role": "main",
    "position": 0
  },
  "message": "Add Track_Artist success."
}
```

**常見 Error Types**：`MissingParameter`, `TrackNotFound`, `ArtistNotFound`, `InvalidValue`, `OutOfRange`, `DatabaseError`

---

#### `track.get_artists`
查詢指定曲目的完整演出者名單，依角色權重（`main > featured > remixer > producer > conductor > performer > engineer`）、`position`（非空優先、升冪）、名稱與 `artist_id` 排序。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "artists": [
      {
        "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
        "name": "YOASOBI",
        "role": "main",
        "position": 0
      }
    ]
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `TrackNotFound`, `DatabaseError`

---

#### `track.set_artists`
在單一交易內原子替換曲目的完整演出者名單；支援以 `artist_id` 參照既有藝人或以 `name` 自動解析／建立藝人，並對重複藝人依較高角色權重與較小 `position` 去重。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `artists` | `array<object>` | 是 | 新演出者名單（上限 128 筆，空陣列表示清空）；每筆必填 `role`，並互斥指定 `artist_id`（UUID）或 `name`（非空白單行字串 ≤ 512），選填 `position`（整數 `>= 0`，不可為 `null`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "artists": [
      {
        "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
        "name": "YOASOBI",
        "role": "main",
        "position": 0
      }
    ]
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `TrackNotFound`, `ArtistNotFound`, `Conflict`, `DatabaseError`

---

#### `UpdateTrackArtist`
更新曲目中演出者的角色或排序序號。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `artist_id` | `string` | 是 | 演出者 UUID。 |
| `role` | `string` | 否 | 新角色列舉值（同 `AddTrackArtist`，不可為 `null`）。 |
| `position` | `integer` | 否 | 新排序序號（整數 `>= 0`，不可為 `null`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
    "role": "featured",
    "position": 1
  },
  "message": "Update Track_Artist success."
}
```

**常見 Error Types**：`RelationNotFound`, `InvalidValue`, `OutOfRange`, `DatabaseError`

---

#### `RemoveTrackArtist`
解除曲目與演出者的關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `artist_id` | `string` | 是 | 演出者 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "message": "Remove Track_Artist success."
}
```

**常見 Error Types**：`RelationNotFound`, `DatabaseError`

---

#### `AddTrackAlbum`
建立曲目與專輯之收錄關聯並可指定曲序與碟片編號（Schema v2）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `album_id` | `string` | 是 | 專輯 UUID。 |
| `position` | `integer` | 否 | 曲目在專輯中的曲序編號（`int32` 範圍，不可為 `null`）。 |
| `disc_number` | `integer` | 否 | 曲目所在碟片編號（`1..INT32_MAX`，不可為 `null`）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "album_id": "9f8e7d6c-5b4a-3210-fedc-ba9876543210",
    "position": 1,
    "disc_number": 1
  },
  "message": "Add Track_Album success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `TrackNotFound`, `AlbumNotFound`, `DatabaseError`

---

#### `UpdateTrackAlbum`
更新曲目在指定專輯中的曲序編號（`position`）與／或碟片編號（`disc_number`，Schema v2）。`position` 與 `disc_number` 至少須提供一項。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `album_id` | `string` | 是 | 專輯 UUID。 |
| `position` | `integer` | 否 | 新曲序編號（`int32` 範圍，不得為 `null`）。 |
| `disc_number` | `integer \| null` | 否 | 1-based 碟片編號（`>= 1`）；顯式傳入 `null` 可清除為 `NULL`。`AddTrackAlbum` 亦支援選填 `disc_number`（`>= 1`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "track_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "album_id": "9f8e7d6c-5b4a-3210-fedc-ba9876543210",
    "position": 3
  },
  "message": "Update Track_Album success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `RelationNotFound`, `DatabaseError`

---

#### `RemoveTrackAlbum`
解除曲目與指定專輯之關聯；若省略 `album_id`，則一次解除該曲目與所有專輯之關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 是 | 曲目 UUID。 |
| `album_id` | `string` | 否 | 專輯 UUID（不得傳入顯式 `null`；省略時移除該曲目全部專輯關聯）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "message": "Remove Track_Album success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `TrackNotFound`, `RelationNotFound`, `DatabaseError`

---

### 3.8 Cover Art 封面圖像領域

#### 封面解析回退邏輯 (Fallback Hierarchy)
- **`GetTrackCover`**：先驗證曲目存在（否則 `404 TrackNotFound`）。優先查詢曲目專屬封面（`is_custom: true`）；若無，自動回退查詢所屬專輯的封面（`is_custom: false`）；若仍無則回傳 `404 NotFound`。
- **`GetAlbumCover`**：先驗證專輯存在（否則 `404 AlbumNotFound`）。優先查詢專輯專屬封面（`is_custom: true`）；若無，自動回退查詢 `Track_Album.position ASC` 第一首具封面的曲目封面（`is_custom: false`）；若仍無則回傳 `404 NotFound`。
- **`GetArtistCover`**：先驗證演出者存在（否則 `404 ArtistNotFound`）。優先查詢角色為 `artist_avatar` 的頭像圖片（`is_custom: true`）；若無，依序回退查詢該演出者最新發行專輯封面、最新曲目封面（`is_custom: false`）；若仍無則回傳 `404 NotFound`。
- **`GetPlaylistCover`**：先驗證播放清單存在（否則 `404 PlaylistNotFound`）。優先查詢播放清單自訂封面（`is_custom: true`）；若無，自動回退查詢清單中依序第一首具封面之曲目／專輯封面（`is_custom: false`）；若仍無則回傳 `404 NotFound`。
- **`GetTagCover`**：先驗證標籤存在（否則 `404 TagNotFound`）。優先查詢標籤自訂封面（`is_custom: true`）；若無，回退查詢最新標記之曲目／專輯封面（`is_custom: false`）；若仍無則回傳 `404 NotFound`。
- **`GetEntityImages`**：未指定 `role` 時，依語意優先順序排序：`front` > `artist_avatar` > `thumbnail` > `artist_logo` > `artist_banner` > `back` > 其他，其次依 `image_hash ASC`。

---

#### `GetAlbumCover`
解析專輯最佳封面檔案路徑（支援回退至曲目封面）。

**Request 參數**：`album_id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "image_hash": "c1d2e3f4a5b6...",
    "file_hash": "f5e4d3c2b1a0...",
    "path": "/home/ryan/Music/Storage/objects/f5/e4/d3c2b1a0.jpg",
    "mime_type": "image/jpeg",
    "width": 1400,
    "height": 1400,
    "dominant_color": "#2A3B4C",
    "role": "front",
    "is_custom": true
  },
  "status": "success"
}
```

**常見 Error Types**：`AlbumNotFound`, `NotFound`

---

#### `GetTrackCover`
解析曲目封面檔案路徑（支援回退至所屬專輯封面）。

**Request 參數**：`track_id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**：同 `GetAlbumCover`（含 `dominant_color`、`role`、`is_custom`）。

**常見 Error Types**：`TrackNotFound`, `NotFound`

---

#### `GetArtistCover`
解析演出者頭像/封面路徑（`artist_avatar` → 最新專輯封面 → 最新曲目封面）。

**Request 參數**：`artist_id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**：同 `GetAlbumCover`（含 `dominant_color`、`role`、`is_custom`）。

**常見 Error Types**：`ArtistNotFound`, `NotFound`

---

#### `GetPlaylistCover`
解析播放清單封面路徑（自訂封面 → 清單曲目／專輯回退）。

**Request 參數**：`playlist_id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**：同 `GetAlbumCover`（含 `dominant_color`、`role`、`is_custom`）。

**常見 Error Types**：`PlaylistNotFound`, `NotFound`

---

#### `GetTagCover`
解析標籤封面路徑（標籤自訂封面 → 最新標記曲目／專輯回退）。

**Request 參數**：`tag_id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**：同 `GetAlbumCover`（含 `dominant_color`、`role`、`is_custom`）。

**常見 Error Types**：`TagNotFound`, `NotFound`

---

#### `GetWorkCover`
解析作品封面路徑（作品自訂封面 → 關聯曲目／專輯回退）。

**Request 參數**：`work_id` (`string`, 必填, UUID)。

**Response 範例 (`code: 200`)**：同 `GetAlbumCover`（含 `dominant_color`、`role`、`is_custom`）。

**常見 Error Types**：`WorkNotFound`, `NotFound`

---

#### `GetCollectionCoverTiles`
查詢集合型實體（`playlist`、`tag`、`album`、`artist`、`work`）的自訂封面或去重馬賽克拼貼圖磚。Core 會由 `Entity` 資料表權威查表取得 `entity_type`，不接受用戶端傳入 `entity_type`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 實體 UUID（限 `playlist`、`tag`、`album`、`artist`、`work`）。 |
| `max_tiles` | `integer` | 否 | 最多回傳圖磚數（`1..16`，預設 `9`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "entity_id": "44444444-4444-4444-8444-444444444444",
    "entity_type": "playlist",
    "mode": "mosaic",
    "primary": {
      "image_hash": "c1d2e3f4...",
      "file_hash": "c1d2e3f4...",
      "path": "/path/to/objects/c1/d2/c1d2e3f4....png",
      "mime_type": "image/png",
      "width": 600,
      "height": 600,
      "dominant_color": "",
      "role": "front",
      "is_custom": false
    },
    "tiles": [ ... ]
  },
  "status": "success"
}
```
- `mode` 可能為 `"custom"`（具有 `front` / `thumbnail` / `artist_avatar` 自訂封面）、`"mosaic"`（至少 1 張去重候選圖磚）或 `"empty"`（`primary: null`, `tiles: []`）。

**常見 Error Types**：`EntityNotFound`, `InvalidValue`, `OutOfRange`

---

#### `GetEntityImages`
取得特定實體關聯之所有圖像清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 實體 UUID（Track, Album, Artist, Playlist, Tag）。 |
| `role` | `string` | 否 | 圖像角色篩選（如 `"front"`, `"back"`, `"artist_avatar"`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "image_hash": "c1d2e3f4a5b6...",
      "file_hash": "f5e4d3c2b1a0...",
      "path": "/home/ryan/Music/Storage/objects/f5/e4/d3c2b1a0.jpg",
      "mime_type": "image/jpeg",
      "width": 1400,
      "height": 1400,
      "dominant_color": "#2A3B4C",
      "role": "front"
    }
  ],
  "status": "success"
}
```

**常見 Error Types**：`NotFound`, `DatabaseError`

---

#### `IngestImage`
驗證本機圖片檔案（Magic Bytes 支援 PNG/JPEG/WebP/GIF/BMP/TIFF/AVIF/HEIC，大小上限 25 MiB），於 `BEGIN IMMEDIATE` 交易內寫入 CAS、`Asset`、`Image` 與 `Source_Data`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `source_path` | `string` | 是 | 本機圖片檔案路徑（必填非空 regular file，<= 25 MiB）。 |
| `source_type` | `string` | 否 | 來源類型（預設 `"local_import"`）。 |
| `note` | `string` | 否 | 備註文字。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "image_hash": "c1d2e3f4...",
    "file_hash": "c1d2e3f4...",
    "path": "/path/to/objects/c1/d2/c1d2e3f4....png",
    "mime_type": "image/png",
    "width": 1000,
    "height": 1000,
    "file_size": 124512,
    "dominant_color": ""
  },
  "status": "success"
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `NotFound`, `OperationFailed`, `DatabaseError`

---

#### `SetEntityImage`
將既有 `Image` 以指定角色綁定至目標 `Entity`，並更新 `Entity.updated_at`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `image_hash` | `string` | 是 | 圖像 SHA-256 雜湊值。 |
| `role` | `string` | 是 | 16 種合法 `Entity_Images.role` 之一。 |
| `replace_role` | `boolean` | 否 | 是否替換同角色舊圖（單槽角色 `front`, `artist_avatar`, `artist_banner`, `artist_logo`, `back`, `thumbnail` 預設 `true`；多圖角色預設 `false`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "entity_id": "11111111-1111-4111-8111-111111111111",
    "image_hash": "c1d2e3f4...",
    "file_hash": "c1d2e3f4...",
    "path": "/path/to/objects/c1/d2/c1d2e3f4....png",
    "mime_type": "image/png",
    "width": 1000,
    "height": 1000,
    "dominant_color": "",
    "role": "front"
  },
  "status": "success"
}
```

**常見 Error Types**：`EntityNotFound`, `NotFound`, `InvalidValue`, `MissingParameter`

---

#### `UnlinkEntityImage`
解除實體與圖像的關聯並更新 `Entity.updated_at`。`image_hash` 與 `role` 至少須提供其一。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `image_hash` | `string` | 否 | 指定移除之圖像雜湊（與 `role` 至少擇一）。 |
| `role` | `string` | 否 | 指定移除之角色（與 `image_hash` 至少擇一）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "entity_id": "11111111-1111-4111-8111-111111111111",
    "removed_count": 1
  },
  "status": "success"
}
```

**常見 Error Types**：`EntityNotFound`, `RelationNotFound`, `MissingParameter`, `InvalidValue`

---

#### `ListImages`
分頁列舉資料庫中的所有圖像，或篩選特定集合／實體所屬曲目與專輯的去重候選圖像清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `offset` | `integer` | 否 | 偏移量（`>= 0`，預設 `0`）。 |
| `limit` | `integer` | 否 | 筆數上限（`1..200`，預設 `50`）。 |
| `entity_id` | `string` | 否 | 若提供則驗證實體存在，並回傳所屬曲目／專輯與實體本身的去重候選圖像。 |
| `search` | `string` | 否 | 關鍵字搜尋（大小寫不敏感，比對 `image_hash` 及關聯實體之名稱／標題；空字串或 `null` 表示不過濾）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "image_hash": "c1d2e3f4...",
        "file_hash": "c1d2e3f4...",
        "path": "/path/to/objects/c1/d2/c1d2e3f4....png",
        "mime_type": "image/png",
        "width": 1000,
        "height": 1000,
        "file_size": 124512,
        "dominant_color": "",
        "reference_count": 2,
        "source_label": "Example Album"
      }
    ],
    "total": 1,
    "offset": 0,
    "limit": 50
  },
  "status": "success"
}
```

**常見 Error Types**：`EntityNotFound`, `InvalidValue`, `OutOfRange`, `DatabaseError`

---

### 3.9 Text & Entity_Text 文本與歌詞領域

本領域負責儲存與查詢關聯至任何核心實體（`track`、`album`、`artist`、`work`、`playlist`）的純文字／時間軸文本資產（歌詞、翻譯、羅馬音、簡介、唱片內頁說明等）。

#### 核心資料模型與設計契約 (UI 開發者必讀)
1. **三層去重與不可變模型**：
   - **物理檔案層 (`Asset` + `objects/`)**：Core 在寫入前會統一將換行符號 `\r\n` 與孤立 `\r` 正規化為 `\n`，再以正規化後的 UTF-8 bytes 計算 `file_hash = SHA-256(utf8_bytes)`。若相同位元組已存在於 CAS，不會重複寫入磁碟。
   - **邏輯文本層 (`Text`)**：`text_hash = SHA-256(format + "\0" + language + "\0" + utf8_bytes)`。每份 `Text` 記錄**完全不可變**，且 `Text.language` 是語系資訊的唯一權威來源（SSOT）。
   - **關聯層 (`Entity_Text`)**：僅儲存 `(entity_id, text_hash, role)`。同一實體可掛載多份文本（例如原文歌詞、中文翻譯、多版本 LRC）。
2. **合法列舉值**：
   - `format`：`"lrc"`, `"txt"`, `"srt"`, `"ttml"`
   - `role`：`"lyrics"`, `"lyrics_translation"`, `"lyrics_transliteration"`, `"description"`, `"biography"`, `"liner_notes"`, `"credits"`, `"review"`, `"trivia"`, `"other"`
3. **字元編碼與大小限制**：
   - Core 僅接受合法的 **UTF-8** 字串，單筆內容上限為 **2 MiB**。
   - `content` 僅允許 `\t`、`\n`、`\r` 三種空白控制字元，嚴格拒絕其餘 C0/C1 控制字元（`U+0000–U+001F`、`U+007F`、`U+0080–U+009F`），且 Core 不會靜默刪改內容（以確保寫入前的雜湊計算透明）。
   - **UI 實作指引**：若 UI 從使用者本機讀取 `.lrc` / `.txt`（可能為 Big5、GBK、Shift-JIS、UTF-16），或從 PDF／Word／網頁剪貼簿貼上歌詞（可能夾帶 `\x0B`/`\x0C` 或 CP1252 誤轉產生的 `U+0080–U+009F`），請先在 UI 層完成轉碼與不可見控制字元偵測，並提示使用者清理或轉為換行、預覽確認後再呼叫 `text.save`。

---

#### `text.save`
將 UTF-8 文本寫入 CAS 並關聯至目標實體，或將既有的 `text_hash` 直接掛載到另一個實體。

> **重要行為：保留既有項目（不自動覆蓋）**  
> 呼叫 `text.save` 存入相同 `(role, language)` 的新版本歌詞（不同 `text_hash`）時，Core **不會自動刪除舊項目**，而是保留舊關聯並新增這筆關聯，並在回應中回傳 `existing_same_slot_count`（若針對**完全相同 `(entity_id, text_hash)`** 重新呼叫並指定不同 `role`，則會更新該筆關聯的 `role`）。  
> **UI 實作指引**：當 `existing_same_slot_count > 0` 時，UI 應提示使用者「此曲目／實體已存在其他同語言與類型的歌詞／文本」，並可透過 `text.get_entity_texts` 列出舊項目讓使用者勾選是否呼叫 `text.unlink` 刪除。

**Request 參數（互斥二選一模式）**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID（Track, Album, Artist, Work, Playlist；不支援 `Tag`）。 |
| `role` | `string` | 是 | 文本角色，見上方合法 `role` 列舉值。 |
| `content` | `string` | 條件必填 | UTF-8 文本內容（自動剝除開頭 BOM 並將 `\r\n`/`\r` 正規化為 `\n`；不可全空白，不可含 `\t`/`\n`/`\r` 以外之 C0/C1 控制字元，上限 2 MiB）。**與 `text_hash` 互斥**（不可同時傳或皆不傳）。 |
| `format` | `string` | 條件必填 | 傳入 `content` 時**必填**（`"lrc"`, `"txt"`, `"srt"`, `"ttml"`）；傳入 `text_hash` 時**不可傳入**。 |
| `language` | `string` | 否 | 語系標籤（如 `"zh-TW"`, `"jpn"`, `"eng"`；有效 UTF-8、無控制字元、上限 64 bytes），省略、`null` 或空字串皆正規化為 `""`。傳入 `text_hash` 時**不可傳入**。 |
| `text_hash` | `string` | 條件必填 | 既有的 `Text.text_hash`，用於將同一份文本跨實體掛載。**與 `content` 互斥**；不可同時帶 `format` 或 `language`。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "text_hash": "5d41402abc4b2a76b9719d911017c592...",
    "file_hash": "e3b0c44298fc1c149afbf4c8996fb924...",
    "language": "zh-TW",
    "encoding": "utf-8",
    "format": "lrc",
    "role": "lyrics",
    "existing_same_slot_count": 1
  },
  "message": "Save Text success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`（XOR 衝突、非法 `format`/`role`、`language` 不合法、空白內容、非法 UTF-8 或含不允許之控制字元）, `OutOfRange`（超過 2 MiB）, `OperationFailed`（CAS 寫入失敗）, `NotFound`（`entity_id` 或 `text_hash` 不存在）, `DatabaseError`

---

#### `text.get`
讀取單筆文本的中繼資料與完整 UTF-8 `content` 內容。

> **UI 實作指引 (409 歧義保護)**  
> - 若已知 `text_hash`（例如從清單選取），請直接傳 `{"text_hash": "..."}`，保證零歧義且不可再帶 `role` / `language`。  
> - 若以 `{"entity_id": "..."}` 查詢，可省略 `role` 與 `language`（適合只有單一歌詞的曲目）。一旦該實體符合條件的文本**超過 1 筆**，Core 會拒絕隨機挑選並回傳 **`409 Conflict`**。UI 收到 `Conflict` 時，應呼叫 `text.get_entity_texts` 取得多筆中繼資料列表供選擇，再以選定的 `text_hash` 呼叫 `text.get`。

**Request 參數（互斥二選一模式）**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `text_hash` | `string` | 條件必填 | 精準讀取指定 `Text` 內容。**與 `entity_id` 互斥**；不可同時傳入 `role` 或 `language`。 |
| `entity_id` | `string` | 條件必填 | 依實體 UUID 查詢單筆文本。**與 `text_hash` 互斥**。 |
| `role` | `string` | 否 | 僅適用於 `entity_id` 模式，依角色篩選。 |
| `language` | `string` | 否 | 僅適用於 `entity_id` 模式，依語系篩選；省略或 `null` 表示不過濾，傳入 `""` 則精準篩選未標記語系（`language == ""`）的項目。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "text_hash": "5d41402abc4b2a76b9719d911017c592...",
    "file_hash": "e3b0c44298fc1c149afbf4c8996fb924...",
    "language": "zh-TW",
    "encoding": "utf-8",
    "format": "lrc",
    "role": "lyrics",
    "content": "[00:12.30]第一句歌詞\n[00:18.50]第二句歌詞"
  }
}
```
*註：以 `text_hash` 直接查詢時，`data.role` 會是 `null`（因為同一份 `Text` 可能以不同角色掛載於不同實體）。*

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `OperationFailed`（檔案讀取失敗或 CAS 內容損毀）, `NotFound`（實體、`text_hash` 或符合條件的項目為 0 筆）, `Conflict` (`409`，符合條件超過 1 筆), `AssetNotFound`（CAS 實體檔遺失）, `DatabaseError`

---

#### `text.get_entity_texts`
列舉實體關聯之所有文本**中繼資料清單**（不含 `content` 內容，適合用於渲染語言/版本選單或刪除確認清單）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `role` | `string` | 否 | 依角色過濾。 |
| `language` | `string` | 否 | 依語系過濾；省略或 `null` 表示不過濾，傳入 `""` 則精準篩選未標記語系（`language == ""`）的項目。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "text_hash": "5d41402abc4b2a76b9719d911017c592...",
      "file_hash": "e3b0c44298fc1c149afbf4c8996fb924...",
      "language": "jpn",
      "encoding": "utf-8",
      "format": "lrc",
      "role": "lyrics"
    },
    {
      "text_hash": "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d...",
      "file_hash": "11223344556677889900aabbccddeeff...",
      "language": "zh-TW",
      "encoding": "utf-8",
      "format": "lrc",
      "role": "lyrics_translation"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `NotFound`（`entity_id` 不存在）, `DatabaseError`

---

#### `text.unlink`
解除特定實體與 `Text` 之間的關聯（移除 `Entity_Text` 記錄）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `text_hash` | `string` | 是 | 欲解除關聯之文本 `text_hash`。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "entity_id": "7b8a1c9e-2d3f-4e5a-8b1c-9d0e1f2a3b4c",
    "text_hash": "5d41402abc4b2a76b9719d911017c592..."
  },
  "message": "Unlink Text success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `NotFound`（`entity_id` 不存在）, `RelationNotFound`（該實體未關聯此 `text_hash`）, `DatabaseError`

---

#### UI 串接典型流程速查 (Integration Playbooks)

1. **播放頁載入歌詞 (`NowPlayingView`)**：
   - 先呼叫 `text.get({ "entity_id": trackId, "role": "lyrics" })`。
   - **回傳 `200`**：直接把 `data.content` 交給 `LyricsData.fromLrc(content)` 解析渲染（`lrc` / `txt` 皆相容）。
   - **回傳 `404 NotFound`**：顯示無歌詞空狀態（或讓使用者手動匯入 `.lrc`）。
   - **回傳 `409 Conflict`**：代表該曲目有多份不同語言或版本的歌詞；立即改呼叫 `text.get_entity_texts({ "entity_id": trackId, "role": "lyrics" })`，依使用者偏好語系（或彈出切換選單）挑出 `text_hash`，再呼叫 `text.get({ "text_hash": selectedHash })`。
2. **使用者編輯歌詞或手動匯入本地 `.lrc` sidecar**：
   - 若使用者選擇本地 `.lrc` 檔，由 UI 掃描同目錄並先處理編碼（確保合法 UTF-8）後預覽確認。
   - 呼叫 `text.save({ "entity_id": trackId, "role": "lyrics", "format": "lrc", "language": "zh-TW", "content": utf8Text })`。
   - 檢查回傳 `data.existing_same_slot_count`：若 `> 0`，呼叫 `text.get_entity_texts({ "entity_id": trackId, "role": "lyrics", "language": "zh-TW" })` 列出既有項目，彈出確認讓使用者勾選是否以 `text.unlink` 移除舊版。
3. **匯入音訊檔 (`ImportTrack`) 與內嵌歌詞控制**：
   - 匯入面板提供「匯入音檔內嵌歌詞」勾選框，呼叫 `ImportTrack({ "source_path": path, "import_embedded_lyrics": userChecked })`。
   - 若回傳的 `data.imported_texts` 非空，UI 可在匯入通知中顯示已自動附加的歌詞語言與格式，並提供「移除」按鈕直接呼叫 `text.unlink` 撤銷。

---

### 3.10 System Config 系統設定領域

管理 Lyra Core 的持久化與執行期系統設定（涵蓋 `storage`、`database`、`audio`、`ingestion` 四大分類）。

#### `system.get_config`
取得目前系統設定的完整快照。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "storage": {
      "storage_root": "/home/ryan/Music/Storage",
      "database_path": "/home/ryan/Music/Storage/lyra.db",
      "cas_objects_dir": "/home/ryan/Music/Storage/objects"
    },
    "database": {
      "cache_size_kb": 131072,
      "mmap_size_bytes": 536870912,
      "busy_timeout_ms": 30000,
      "wal_autocheckpoint": 1000
    },
    "audio": {
      "output_device_id": "default",
      "volume": 1.0,
      "buffer_size_frames": 1024,
      "exclusive_mode": false,
      "volume_mode": "fixed",
      "resampler_quality": "soxr_hq",
      "dsd_mode": "dop"
    },
    "ingestion": {
      "parallel_threads": 0,
      "detected_cpu_cores": 8,
      "mode": "full"
    }
  }
}
```

**常見 Error Types**：`DatabaseError`

---

#### `system.set_config`
以巢狀部分更新（Partial Patch）方式修改系統設定。核心強制執行 Anti-Phantom Settings（拒絕未知分類與未知鍵名）、唯讀欄位保護，以及硬體參數 Pre-flight 驗證與 LIFO 原子回滾；成功後回傳更新後的完整設定快照。

**Request 參數（依分類傳入欲更新之欄位）**

| 分類與欄位 | 型別 | 可寫 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `storage.storage_root` | `string` | 否 | 唯讀；修改將回傳 `InvalidValue`。 |
| `storage.database_path` | `string` | 否 | 唯讀；修改將回傳 `InvalidValue`。 |
| `storage.cas_objects_dir` | `string` | 否 | 唯讀；修改將回傳 `InvalidValue`。 |
| `database.cache_size_kb` | `integer` | 是 | SQLite 快取大小（KiB），範圍 `1024` ~ `4194304`（預設 `131072`）。 |
| `database.mmap_size_bytes` | `integer` | 是 | SQLite mmap 大小（bytes），範圍 `0` ~ `107374182400`（預設 `536870912`）。 |
| `database.busy_timeout_ms` | `integer` | 是 | SQLite 鎖等待逾時（ms），最小值 `1000`（預設 `30000`）。 |
| `database.wal_autocheckpoint` | `integer` | 是 | WAL 自動 checkpoint 頁數，最小值 `10`（預設 `1000`）。 |
| `audio.output_device_id` | `string` | 是 | 音訊輸出設備 ID（預設 `"default"`）。 |
| `audio.volume` | `number` | 是 | 軟體音量，範圍 `0.0` ~ `1.0`（預設 `1.0`）。 |
| `audio.buffer_size_frames` | `integer` | 是 | 音訊緩衝區幀數。 |
| `audio.exclusive_mode` | `boolean` | 是 | 是否啟用獨佔模式（預設 `false`）。 |
| `audio.volume_mode` | `string` | 是 | 音量模式：`"linear"`, `"log"`, `"fixed"`（預設 `"fixed"`）。 |
| `audio.resampler_quality` | `string` | 是 | 重採樣品質：`"native"`, `"sinc_medium"`, `"soxr_hq"`（預設 `"soxr_hq"`）。 |
| `audio.dsd_mode` | `string` | 是 | DSD 播放模式：`"dop"`, `"pcm_transcode"`（預設 `"dop"`）。 |
| `ingestion.parallel_threads` | `integer` | 是 | 匯入平行執行緒數，`0` ~ `1024`（`0` 表示自動，預設 `0`）。 |
| `ingestion.detected_cpu_cores` | `integer` | 否 | 唯讀；系統偵測之 CPU 核心數。 |
| `ingestion.mode` | `string` | 是 | 匯入模式：`"fast"`, `"full"`（預設 `"full"`）。 |

**Response 範例 (`code: 200`)**
回傳與 `system.get_config` 相同結構的更新後完整設定物件。

**常見 Error Types**：`InvalidCommandFormat`, `InvalidValue`（空物件、未知分類/鍵名、唯讀鍵、型別或列舉錯誤）, `OutOfRange`, `DeviceUnavailable`, `OperationFailed`（重入更新衝突）, `DatabaseError`

---

### 3.11 Tag 標籤領域

提供跨實體（`track`, `album`, `artist`, `work`, `playlist`）的分類標籤建立、刪除與關聯管理。

#### `tag.list`
分頁查詢標籤清單，支援關鍵字與分類過濾。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `offset` / `limit` / `search` | - | 否 | 通用分頁與搜尋參數。 |
| `category` | `string` | 否 | 依標籤分類精準過濾（不可全空白，自動修剪前後空白）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "a1b2c3d4-1111-4222-8333-444455556666",
        "name": "Romantic",
        "category": "era"
      }
    ],
    "total": 1
  }
}
```

**常見 Error Types**：`InvalidValue`, `OutOfRange`, `DatabaseError`

---

#### `tag.create`
建立標籤實體。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `name` | `string` | 是 | 標籤名稱（不可全空白，自動修剪前後空白）。 |
| `category` | `string` | 否 | 標籤分類（不可全空白；省略時預設為 `"general"`）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "a1b2c3d4-1111-4222-8333-444455556666",
    "name": "Romantic",
    "category": "era"
  },
  "message": "Create Tag success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `DatabaseError`

---

#### `tag.update`
更新指定標籤的名稱或分類（至少需提供 `name` 或 `category` 之一）。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 標籤 UUID。 |
| `name` | `string` | 否 | 標籤名稱（單行非空白字串；不可為 `null` 或空字串）。 |
| `category` | `string` | 否 | 標籤分類（單行非空白字串；不可為 `null` 或空字串）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "a1b2c3d4-1111-4222-8333-444455556666",
    "name": "Romantic Era",
    "category": "era",
    "created_at": "2026-03-19 12:00:00"
  },
  "message": "Update Tag success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `TagNotFound`, `DatabaseError`

---

#### `tag.delete`
刪除指定標籤實體及其所有實體關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 標籤 UUID。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "a1b2c3d4-1111-4222-8333-444455556666"
  },
  "message": "Delete Tag success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `TagNotFound`, `DatabaseError`

---

#### `tag.assign`
將標籤掛載至指定實體。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `tag_id` | `string` | 是 | 標籤 UUID。 |
| `entity_type` | `string` | 否 | 選填實體型別校驗：`track`, `album`, `artist`, `work`, `playlist`。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "entity_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "tag_id": "a1b2c3d4-1111-4222-8333-444455556666"
  },
  "message": "Assign Tag success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `NotFound`（實體不存在）, `TagNotFound`, `DatabaseError`

---

#### `tag.remove`
解除實體與標籤的關聯。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `tag_id` | `string` | 是 | 標籤 UUID。 |
| `entity_type` | `string` | 否 | 選填實體型別校驗：`track`, `album`, `artist`, `work`, `playlist`。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "entity_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
    "tag_id": "a1b2c3d4-1111-4222-8333-444455556666"
  },
  "message": "Remove Tag success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `NotFound`（實體不存在）, `RelationNotFound`, `DatabaseError`

---

#### `tag.get_entity_tags`
取得指定實體關聯之所有標籤清單。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `entity_id` | `string` | 是 | 目標實體 UUID。 |
| `entity_type` | `string` | 否 | 選填實體型別校驗：`track`, `album`, `artist`, `work`, `playlist`。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "id": "a1b2c3d4-1111-4222-8333-444455556666",
      "name": "Romantic",
      "category": "era"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `NotFound`（實體不存在）, `DatabaseError`

---

#### `tag.get_entities`
反查指定標籤所關聯的所有實體（可選依 `entity_type` 過濾），結果依 `entity_type ASC, entity_id ASC` 排序。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `tag_id` | `string` | 是 | 標籤 UUID。 |
| `entity_type` | `string` | 否 | 選填實體型別過濾：`track`, `album`, `artist`, `work`, `playlist`。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": [
    {
      "entity_id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
      "entity_type": "track"
    }
  ]
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `TagNotFound`, `DatabaseError`

---

### 3.12 Source Data 來源追蹤領域

記錄實體檔案資產（`Asset`）的原始來源、原始路徑與匯入備註。

#### `source_data.get_by_asset`
依檔案雜湊值取得對應的 `Source_Data` 來源追蹤記錄。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `file_hash` | `string` | 是 | 檔案資產 SHA-256 雜湊值（不可全空白，自動修剪前後空白）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "id": "5c2e9f14-7b8a-4e5a-8b1c-9d0e1f2a3b4c",
    "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
    "source_type": "cd_rip",
    "original_path": "/mnt/rips/chopin_01.flac",
    "created_at": "2026-07-14 12:00:00",
    "note": "Exact Audio Copy secure rip"
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `AssetNotFound`, `NotFound`（該資產無 `SourceData` 記錄）, `DatabaseError`

---

#### `source_data.create`
為既有檔案資產建立 `Source_Data` 來源追蹤記錄。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `file_hash` | `string` | 是 | 既有檔案資產 SHA-256 雜湊值（不可全空白）。 |
| `source_type` | `string` | 否 | 來源類型標記（如 `"cd_rip"`, `"digital_download"`，預設 `""`）。 |
| `original_path` | `string` | 否 | 原始檔案路徑（預設 `""`）。 |
| `note` | `string` | 否 | 來源備註（支援多行文字，預設 `""`）。 |

**Response 範例 (`code: 201`)**
```json
{
  "code": 201,
  "data": {
    "id": "5c2e9f14-7b8a-4e5a-8b1c-9d0e1f2a3b4c",
    "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
    "source_type": "cd_rip",
    "original_path": "/mnt/rips/chopin_01.flac",
    "created_at": "2026-07-14 12:00:00",
    "note": "Exact Audio Copy secure rip"
  },
  "message": "Create SourceData success."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `AssetNotFound`, `DatabaseError`

---

### 3.13 Library 曲庫聚合查詢領域

提供單次 CTE + FTS5 全文搜尋與批次投影查詢，避免列表渲染產生 `N + 1` RPC 往返。

#### `library.query_tracks`
以單次資料庫查詢完成全文檢索、多維實體過濾、確定性排序（`NULL` 排序鍵一律置底）與完整投影補水（包含有序多藝人陣列 `artists`、標籤集合 `tag_ids`、主要或錨定專輯資訊與音訊版本數 `version_count`）。

**Request 參數**

所有參數皆為選填；未知參數鍵名或顯式 `null` 皆採 fail-fast 回傳 `400 InvalidValue`。

| 欄位 | 型別 | 必填 | 預設值 | 邊界與說明 |
| :--- | :--- | :---: | :---: | :--- |
| `search` | `string` | 否 | — | 單行搜尋字串（純空白忽略）。使用 FTS5 前綴跨實體搜尋（`Track_FTS` / `Work_FTS` / `Artist_FTS` / `Album_FTS`），純標點查詢自動回退跳脫 `LIKE`。 |
| `sort_by` | `string` | 否 | `"title"` | 排序欄位列舉：`title` \| `artist` \| `album` \| `duration` \| `year` \| `created_at` \| `updated_at` \| `position` \| `sample_rate` \| `bit_depth`。 |
| `sort_dir` | `string` | 否 | `"asc"` | 排序方向：`asc` \| `desc`。`NULL` 排序鍵一律排在最後。 |
| `artist_id` | `string` | 否 | — | 依演出者 UUID 過濾。 |
| `album_id` | `string` | 否 | — | 依專輯 UUID 過濾（同時作為 `album_id`/`album_title`/`track_number` 錨定專輯）。 |
| `work_id` | `string` | 否 | — | 依音樂作品 UUID 過濾。 |
| `tag_id` | `string` | 否 | — | 依標籤 UUID 過濾。 |
| `playlist_id` | `string` | 否 | — | 依播放清單 UUID 過濾。 |
| `limit` | `integer` | 否 | `200` | 單頁筆數，範圍 `1..2000`（超界回 `400 OutOfRange`）。 |
| `offset` | `integer` | 否 | `0` | 分頁起始偏移量，需 `>= 0`（超界回 `400 OutOfRange`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "items": [
      {
        "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
        "pcm_hash": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
        "work_id": "11111111-2222-4333-8444-555555555555",
        "work_title": "Etude Op. 25, No. 11",
        "title": "Winter Wind",
        "recording_year": 2024,
        "recording_month": 5,
        "recording_day": 12,
        "recording_location": "Tokyo",
        "duration": 180000,
        "isrc": "USRC17607839",
        "musicbrainz_id": null,
        "ytm_id": null,
        "spotify_id": null,
        "created_at": "2026-12-13 12:00:00",
        "updated_at": "2026-12-13 12:00:00",
        "artist_name": "Frédéric Chopin",
        "album_id": "9f8e7d6c-5b4a-3210-fedc-ba9876543210",
        "album_title": "Complete Etudes",
        "track_number": 1,
        "format": "FLAC",
        "sample_rate": 96000,
        "bit_depth": 24,
        "version_count": 3,
        "artists": [
          {
            "artist_id": "3a4b5c6d-7e8f-9a0b-1c2d-3e4f5a6b7c8d",
            "name": "Frédéric Chopin",
            "role": "main",
            "position": 1
          }
        ],
        "tag_ids": ["aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"]
      }
    ],
    "total_count": 42,
    "offset": 0,
    "limit": 200
  }
}
```

**常見 Error Types**：`InvalidCommandFormat`, `InvalidValue`, `OutOfRange`, `DatabaseError`

---

### 3.14 CAS 儲存維護領域

提供內容定址儲存（CAS）容量統計、完整性校驗、孤兒清理與波形快取維護能力。

#### `cas.stats`
取得 CAS 物件數、按類型分類之儲存空間、磁碟實體比對狀態、波形快取大小、資料庫大小與孤兒資產統計。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "total_objects": 128,
    "total_bytes": 482344960,
    "audio_bytes": 461373440,
    "image_bytes": 20901888,
    "text_bytes": 69632,
    "other_bytes": 0,
    "disk_objects": 128,
    "disk_bytes": 482344960,
    "has_disk_mismatch": false,
    "waveform_cache_bytes": 524288,
    "database_bytes": 4194304,
    "orphaned_count": 0,
    "orphaned_bytes": 0
  }
}
```

**常見 Error Types**：`InvalidValue`, `OperationFailed`, `DatabaseError`

---

#### `cas.verify_all`
掃描並以 SHA-256 驗證全部 CAS 追蹤物件與磁碟檔案完整性，回報遺失、損毀與未追蹤檔案清單。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "checked": 128,
    "valid": 128,
    "missing": 0,
    "corrupted": 0,
    "untracked": 0,
    "mismatches": []
  }
}
```
*註：`mismatches` 陣列每筆元素包含 `{ file_hash, reason, expected_hash, actual_hash, path }`。*

**常見 Error Types**：`InvalidValue`, `OperationFailed`, `DatabaseError`

---

#### `cas.prune_orphans`
列舉或刪除未受任何實體參照之孤兒 CAS 資產與未追蹤檔案，支援乾跑預覽（`dry_run`）與指定雜湊白名單清理（`file_hashes`）。

**Request 參數**

| 欄位 | 型別 | 必填 | 預設值 | 邊界與說明 |
| :--- | :--- | :---: | :---: | :--- |
| `dry_run` | `boolean` | 否 | `false` | 為 `true` 時僅盤點回傳孤兒清單、預計回收實體計數與可釋放容量，不實際刪除檔案或記錄（不得為 `null`）。 |
| `file_hashes` | `string[]` | 否 | — | 選填之目標 SHA-256 雜湊白名單，每個元素皆須為非空單行有效 UTF-8 字串（不得為 `null`）。 |
| `prune_unreferenced_audio` | `boolean` | 否 | `false` | 選填啟用回收未被任何 `Track` 參照之 `Audio` 記錄（仍作為保留中 `Audio` 之 `parent_hash` 者受保護不刪；不得為 `null`）。 |
| `prune_unreferenced_images` | `boolean` | 否 | `false` | 選填啟用回收未被任何 `Entity_Images` 參照之 `Image` 記錄（不得為 `null`）。 |
| `prune_unreferenced_texts` | `boolean` | 否 | `false` | 選填啟用回收未被任何 `Entity_Text` 參照之 `Text` 記錄（不得為 `null`）。 |
  - Supplying `file_hashes` (either explicit empty `[]` or a non-empty allowlist) matches identically across `dry_run: true` and `dry_run: false`: enabled `prune_unreferenced_*` flags admit unreferenced `Audio`, `Image`, and `Text` records that require zero extra blob deletions (no backing `Asset` row, all backing `Asset` rows matched by `file_hashes` and unblocked, or any remaining backing `Asset` rows pinned by a surviving entity so zero extra blob deletions are required). Passing `file_hashes: []` leaves all `Asset` rows and disk blobs untouched while still evaluating/pruning zero-blob unreferenced entities; omitting `file_hashes` performs a full sweep.

回傳 `data` 亦包含 `pruned_audio_count`、`pruned_image_count`、`pruned_text_count` 及對應雜湊陣列 `pruned_audio_hashes`、`pruned_image_hashes`、`pruned_text_hashes`。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "dry_run": true,
    "deleted_count": 0,
    "freed_bytes": 0,
    "orphans": [
      {
        "file_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
        "source": "database",
        "path": "/home/ryan/Music/Storage/objects/a1/b2/a1b2c3...flac",
        "file_exists": true,
        "file_size": 31457280,
        "mime_type": "audio/flac",
        "asset_type": "audio",
        "created_at": "2026-12-01 10:00:00",
        "source_data": [],
        "inspection": {}
      }
    ],
    "failed_files": []
  }
}
```

**常見 Error Types**：`InvalidValue`, `OperationFailed`, `DatabaseError`

---

#### `cas.clear_waveforms`
清除本機波形快取目錄下所有 `.bin` 波形快取檔（不影響音訊原檔與資料庫）。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "cleared_files": 24,
    "freed_bytes": 524288
  }
}
```

**常見 Error Types**：`InvalidValue`, `OperationFailed`

---

#### `audio.set_family_root`
原子化將單層星狀拓撲家族中的指定 `Audio` 升格為新的根母帶（`parent_hash = NULL`），並將原根母帶與同家族子版本統一改掛於新根母帶之下。
- **Request**：`{"pcm_hash": "<string>"}`（必填，去空白非空單行字串）。
- **Response (`200`)**：`{"root_pcm_hash": "...", "previous_root_pcm_hash": "...", "versions": [...]}`。
- **常見 Error Types**：`MissingParameter`, `InvalidValue`, `AudioNotFound`, `Conflict`, `DatabaseError`。

#### `track.delete`
於單一交易內刪除 `Track` 與對應 `Entity`（級聯清理 `Track_Artist`、`Track_Album`、`Playlist_Track`、`Entity_Tag`、`Entity_Images`、`Entity_Text`），底層 `Audio` 與 `Asset` 記錄保持不變。
- **Request**：`{"id": "<uuid>"}`（必填）。
- **Response (`200`)**：`{"id": "<uuid>"}`。
- **常見 Error Types**：`MissingParameter`, `InvalidValue`, `TrackNotFound`, `DatabaseError`。

#### `audio.delete`
刪除未受任何 `Track` 參照、且未作為任何子版本 `parent_hash` 之 `Audio` 記錄（級聯清理 `Audio_Asset`，保留底層 `Asset`）。
- **Request**：`{"pcm_hash": "<string>"}`（必填，去空白非空單行字串）。
- **Response (`200`)**：`{"pcm_hash": "<string>"}`。
- **常見 Error Types**：`MissingParameter`, `InvalidValue`, `AudioNotFound`, `Conflict`, `DatabaseError`。

#### `asset.delete`
刪除未受 `Image`/`Text` 參照，且非任何 `Audio` 唯一剩餘 `Audio_Asset` 容器之 `Asset` 資料庫記錄（級聯清理 `Audio_Asset` 與 `Source_Data`；磁碟實體檔案可透過 `cas.prune_orphans` 兩階段回收）。
- **Request**：`{"file_hash": "<string>"}`（必填，去空白非空單行字串）。
- **Response (`200`)**：`{"file_hash": "<string>"}`。
- **常見 Error Types**：`MissingParameter`, `InvalidValue`, `AssetNotFound`, `Conflict`, `DatabaseError`。

---

### 3.15 Database 資料庫維護領域

提供 SQLite 資料庫狀態診斷、編譯期白名單安全資料表瀏覽、WAL Checkpoint、VACUUM 與完整性檢查。

#### `db.stats`
取得 SQLite 檔案容量、WAL 狀態、可回收空間、頁面統計、`schema_version`、`sqlite_version` 與全部 21 張白名單資料表的記錄筆數統計（含 `Artist_Alias`）。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "database_path": "/home/ryan/Music/Storage/lyra.db",
    "database_size_bytes": 4194304,
    "wal_size_bytes": 65536,
    "wal_uncommitted_pages": 16,
    "reclaimable_size_bytes": 0,
    "integrity_status": "OK",
    "page_size_bytes": 4096,
    "page_count": 1024,
    "schema_version": 3,
    "sqlite_version": "3.46.1",
    "journal_mode": "wal",
    "table_stats": [
      {
        "table_name": "Track",
        "record_count": 42,
        "role": "Playback Track Records",
        "is_junction": false,
        "details": null
      }
    ]
  }
}
```

**常見 Error Types**：`InvalidValue`, `DatabaseError`

---

#### `db.browse_table`
透過編譯期靜態白名單（`DatabaseMaintenanceService::kAllowedTables`，共 21 張表，含 `Artist_Alias`）安全分頁瀏覽指定資料表列資料，並支援全欄位轉文字跳脫 `LIKE` 搜尋。

**Request 參數**

| 欄位 | 型別 | 必填 | 預設值 | 邊界與說明 |
| :--- | :--- | :---: | :---: | :--- |
| `table` | `string` | 是 | — | 目標資料表名稱，必須命中編譯期白名單（否則回 `400 InvalidValue`）。 |
| `offset` | `integer` | 否 | `0` | 起始偏移量，`>= 0`（不得為 `null`）。 |
| `limit` | `integer` | 否 | `50` | 單頁筆數，範圍 `1..1000`（不得為 `null`）。 |
| `search` | `string` | 否 | — | 選填全欄位模糊搜尋關鍵字（前後空白自動修剪）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "table": "Track",
    "columns": ["id", "pcm_hash", "work_id", "title", "duration"],
    "rows": [
      {
        "id": "e8d4a1b0-4f92-4d2a-9e1b-3c4d5e6f7a8b",
        "pcm_hash": "0123456789abcdef...",
        "work_id": null,
        "title": "Winter Wind",
        "duration": 180000
      }
    ],
    "total": 42,
    "table_total": 42,
    "offset": 0,
    "limit": 50
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`, `OutOfRange`, `DatabaseError`

---

#### `db.checkpoint`
對資料庫執行 `PRAGMA wal_checkpoint(TRUNCATE)`，將 WAL 日誌頁框刷回主資料庫檔。若目前處於活動交易中則回傳 `409 Conflict`。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "busy": false,
    "log_frames": 16,
    "checkpointed_frames": 16,
    "remaining_frames": 0,
    "wal_size_bytes": 0
  }
}
```

**常見 Error Types**：`InvalidValue`, `Conflict`, `DatabaseError`

---

#### `db.vacuum`
執行 `VACUUM` 重建主資料庫檔案以回收已刪除資料留下之閒置頁面。若目前處於活動交易中則回傳 `409 Conflict`。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "size_before_bytes": 4194304,
    "size_after_bytes": 3145728,
    "reclaimed_bytes": 1048576,
    "checkpoint_busy": false
  }
}
```

**常見 Error Types**：`InvalidValue`, `Conflict`, `DatabaseError`

---

#### `db.integrity_check`
執行 `PRAGMA integrity_check(100)` 驗證 SQLite 檔案結構、索引與約束完整性，並更新快取之 `integrity_status`。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "ok": true,
    "status": "OK",
    "errors": []
  }
}
```

**常見 Error Types**：`InvalidValue`, `DatabaseError`

---

## 4. 音訊播放引擎指令 (Audio Engine Controls)

音訊控制指令提供本機音訊解碼、輸出播放、無縫預載與設備切換能力。

### `audio.play`
起播音訊檔案或實體，支援斷點時間起播。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `file_path` | `string` | 條件必填 | 本機音訊檔案絕對路徑（與下列識別碼四選一）。 |
| `track_id` | `string` | 條件必填 | 曲目 UUID（支援別名 `id`）。 |
| `pcm_hash` | `string` | 條件必填 | 聲學實體 PCM 雜湊值（支援別名 `audio_id`）。 |
| `file_hash` | `string` | 條件必填 | 檔案資產 SHA-256 雜湊值（支援別名 `asset_id`）。 |
| `start_position` | `number` | 否 | 起播秒數（浮點數，預設 `0.0`，支援別名 `start_position_seconds`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "PLAYING",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "",
    "device_id": "default",
    "position": 0.0,
    "duration": 248.52,
    "volume": 1.0
  }
}
```

**常見 Error Types**：`MissingParameter`, `NotFound`, `InvalidValue`

---

### `audio.pause`
暫停當前音訊播放。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "PAUSED",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "",
    "device_id": "default",
    "position": 42.18,
    "duration": 248.52,
    "volume": 1.0
  }
}
```

**常見 Error Types**：`InvalidValue`（目前未處於播放狀態，無法暫停）、`DatabaseError`（播放服務不可用）

---

### `audio.resume`
自暫停狀態恢復播放。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "PLAYING",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "",
    "device_id": "default",
    "position": 42.18,
    "duration": 248.52,
    "volume": 1.0
  }
}
```

**常見 Error Types**：`InvalidValue`（目前未處於暫停狀態，無法恢復）、`DeviceUnavailable`（`503`，音訊輸出設備不可用）、`DatabaseError`（播放服務不可用）

---

### `audio.seek`
跳轉至指定播放時間。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `position` | `number` | 是 | 目標秒數（浮點數，支援別名 `position_seconds`）。 |
| `relative` | `boolean` | 否 | 是否為相對當前位置位移（預設 `false`。若為 `true`，正數快轉、負數倒退）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "PLAYING",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "",
    "device_id": "default",
    "position": 120.0,
    "duration": 248.52,
    "volume": 1.0
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`

---

### `audio.stop`
停止播放並清空解碼與緩衝狀態。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "STOPPED",
    "file_path": "",
    "next_file_path": "",
    "device_id": "default",
    "position": 0.0,
    "duration": 0.0,
    "volume": 1.0
  }
}
```

**常見 Error Types**：無

---

### `audio.set_volume`
調整軟體輸出音量。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `volume` | `number` | 是 | 浮點數音量數值，範圍限制為 `0.0` 至 `1.0`。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "PLAYING",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "",
    "device_id": "default",
    "position": 42.18,
    "duration": 248.52,
    "volume": 0.75
  }
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`

---

### `audio.get_state`
輪詢取得音訊引擎即時狀態快照。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "state": "PLAYING",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "/home/ryan/Music/Storage/objects/12/34/5678.flac",
    "device_id": "default",
    "position": 42.18,
    "duration": 248.52,
    "volume": 0.75
  }
}
```

**常見 Error Types**：無

---

### `audio.preload_next`
預先載入下一首曲目，使當前曲目播畢時能零延遲無縫銜接。`audio.queue_next` 為此命令的同義別名。傳入空字串或空參數可取消預載。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `file_path` | `string` | 條件選填 | 本機音訊檔案路徑。 |
| `track_id` | `string` | 條件選填 | 曲目 UUID（支援別名 `id`）。 |
| `pcm_hash` | `string` | 條件選填 | 聲學實體 PCM 雜湊值（支援別名 `audio_id`）。 |
| `file_hash` | `string` | 條件選填 | 檔案資產 SHA-256 雜湊值（支援別名 `asset_id`）。 |

*註：若未帶入上述任何欄位，或傳入空字串，將清空已排程的預載曲目。*

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "next_file_path": "/home/ryan/Music/Storage/objects/12/34/5678.flac",
    "queued": true
  }
}
```

**常見 Error Types**：`NotFound`, `InvalidValue`

---

### `audio.queue_next`
`audio.preload_next` 之同義別名（共用同一處理器 `handle_audio_queue_next`），請求參數、清除預載語意、回應格式與錯誤代碼完全與 [`audio.preload_next`](#audiopreload_next) 相同。

---

### `audio.list_devices`
列舉本機可用之實體音訊輸出設備。

**Request 參數**：無參數 (`{}`)。

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "current_device_id": "default",
    "devices": [
      {
        "id": "default",
        "name": "Default Audio Device",
        "is_default": true
      },
      {
        "id": "alsa_hw_DAC_0",
        "name": "External USB DAC",
        "is_default": false
      }
    ]
  }
}
```

**常見 Error Types**：無

---

### `audio.set_output_device`
切換實體音訊輸出設備。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `device_id` | `string` | 是 | 目標設備識別碼（來自 `audio.list_devices`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "device_id": "alsa_hw_DAC_0",
    "success": true
  },
  "message": "Output device updated successfully."
}
```

**常見 Error Types**：`MissingParameter`, `InvalidValue`

---

### `audio.compare_versions`
比對多版本錄音之聲學規格與品質指標，並推薦最佳母帶版本。

**評估排序維度**
1. **品質總分 (`quality_score`)**：依解析度（取樣率、位元深度）、格式無損性與聲道數綜合計算。
2. **無損優先**：分數相同時，無損格式優先於有損格式。
3. **檔案容量**：若依舊相同，檔案容量較大者優先。
4. **雜湊字典序**：平手時採 PCM Hash 字典序確保結果確定性。
排名第一者標記為 `is_master: true` 並設為 `recommended_master`。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 條件必填 | 曲目 UUID（自動查詢該曲目所屬版本家族）。 |
| `pcm_hashes` | `array` | 條件必填 | 明確傳入欲比對的 PCM Hash 字串陣列（與 `track_id` 二選一）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "recommended_master": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "versions": [
      {
        "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "format": "FLAC",
        "quality_score": 96,
        "is_lossless": true,
        "file_size": 52428800,
        "is_master": true
      },
      {
        "pcm_hash": "a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef0",
        "format": "MP3",
        "quality_score": 68,
        "is_lossless": false,
        "file_size": 8388608,
        "is_master": false
      }
    ]
  }
}
```

**常見 Error Types**：`MissingParameter`, `TrackNotFound`, `AudioNotFound`, `InvalidValue`

---

### `audio.get_waveform`
取得音訊的時域波形峰值與均方根（RMS）振幅數據。波形計算結果由核心本機二進位檔案自動快取。

**Request 參數**

| 欄位 | 型別 | 必填 | 邊界與說明 |
| :--- | :--- | :---: | :--- |
| `track_id` | `string` | 條件必填 | 曲目 UUID（與 `pcm_hash` 二選一）。 |
| `pcm_hash` | `string` | 條件必填 | 聲學實體 PCM 雜湊值。 |
| `points` | `integer` | 否 | 取樣點數，範圍限制在 `30` 至 `1200` 之間（預設 `300`）。 |
| `preferred_format` | `string` | 否 | 偏好檔案格式（支援別名 `format`）。 |

**Response 範例 (`code: 200`)**
```json
{
  "code": 200,
  "data": {
    "pcm_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "points": 300,
    "peaks": [
      [-0.05, 0.08],
      [-0.32, 0.41],
      [-0.78, 0.82]
    ],
    "rms": [0.04, 0.25, 0.61]
  }
}
```

**常見 Error Types**：`MissingParameter`, `TrackNotFound`, `AudioNotFound`, `OutOfRange`, `NotFound`

---

## 5. 事件推送規格 (Event Callbacks)

引擎在播放狀態轉換時將主動推送 JSON 事件。呼叫端可依執行模型選用對應的註冊介面（兩者可獨立共存）：

- **同步回調 (`lyra_register_event_callback`)**：適用於同步 FFI 呼叫端（如 C/C++、Python `ctypes`），傳入借用指標 `const char *json_event`（僅在當次呼叫期間有效）。
- **所有權轉移回調 (`lyra_register_owned_event_callback`)**：適用於非同步跨執行緒 FFI 監聽器（如 Dart `NativeCallable.listener`），核心會為每筆事件配置獨立字串 `char *json_event`，呼叫端接收後**必須**呼叫 `lyra_free_string(json_event)` 釋放記憶體。

### 事件清單

| 事件名稱 (`event`) | 觸發情境說明 |
| :--- | :--- |
| `audio_state_changed` | 播放狀態躍遷時觸發（起播、暫停、恢復或停止）。 |
| `audio_seek` | 執行進度跳轉完成時觸發。 |
| `audio_volume_changed` | 軟體輸出音量改變時觸發。 |
| `audio_track_changed` | 當前曲目播畢，自動無縫接續下一首預載曲目時觸發。 |
| `audio_ended` | 曲目播放完畢且無後續預載曲目，引擎自動進入停止狀態時觸發。 |
| `audio_device_unavailable` | 播放或恢復過程中偵測到音訊輸出設備不可用、中斷或無法初始化時觸發（`data` 額外攜帶 `"error": "DeviceUnavailable"`）。 |

### 事件資料結構

所有事件均帶有包含引擎當前完整狀態的 `data` 負載：

```json
{
  "event": "audio_state_changed",
  "data": {
    "state": "PLAYING",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "/home/ryan/Music/Storage/objects/12/34/5678.flac",
    "device_id": "default",
    "position": 42.18,
    "duration": 248.52,
    "volume": 0.85,
    "buffer_size_frames": 1024,
    "exclusive_mode": false,
    "exclusive_mode_active": false
  }
}
```

#### `audio_device_unavailable` 事件範例

當輸出設備離線或不可用時，引擎推送 `audio_device_unavailable`，其 `data` 結構與上述狀態快照相同並額外包含 `"error": "DeviceUnavailable"`：

```json
{
  "event": "audio_device_unavailable",
  "data": {
    "state": "PAUSED",
    "file_path": "/home/ryan/Music/Storage/objects/ab/cd/ef01.flac",
    "next_file_path": "",
    "device_id": "alsa_hw_DAC_0",
    "position": 42.18,
    "duration": 248.52,
    "volume": 0.85,
    "buffer_size_frames": 1024,
    "exclusive_mode": false,
    "exclusive_mode_active": false,
    "error": "DeviceUnavailable"
  }
}
```

#### `data` 負載欄位說明

| 欄位 | 型別 | 說明 |
| :--- | :--- | :--- |
| `state` | `string` | 當前引擎狀態，枚舉值為 `"PLAYING"`, `"PAUSED"`, `"STOPPED"`。 |
| `file_path` | `string` | 當前播放音訊檔案之本機路徑（停止時為空字串）。 |
| `next_file_path` | `string` | 目前已預載之下一首音訊路徑（無預載時為空字串）。 |
| `device_id` | `string` | 當前使用中之輸出設備識別碼。 |
| `position` | `number` | 當前播放進度（秒，浮點數）。 |
| `duration` | `number` | 音訊總長度（秒，浮點數）。 |
| `volume` | `number` | 當前音量數值（`0.0` ~ `1.0`）。 |
| `buffer_size_frames` | `integer` | 當前設定之音訊緩衝區幀數。 |
| `exclusive_mode` | `boolean` | 使用者設定之獨佔模式開關。 |
| `exclusive_mode_active` | `boolean` | 底層音訊 Sink 實際是否處於獨佔模式。 |
| `error` | `string` | 選填；僅於 `audio_device_unavailable` 事件中出現，值為 `"DeviceUnavailable"`。 |
