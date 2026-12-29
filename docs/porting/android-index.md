# Android 实现索引

本索引按 [d351ee0](https://github.com/benjamin1108/VerbaTV/tree/d351ee092f2ced4c2ad3485a4362cb9a0af26b35) 的 Java 声明与资源指纹生成。每项函数后附行号，重载与内部类保留。使用时从调用点追至数据源和界面，区分当前版本可达路径与上游可选路径。函数名只能用来定位，不能作为移植成功的证据。

## 0.3.6 增量

- [ModelWindow.first](../../smarttubetv/src/main/java/dev/luma/youtubetv/ModelWindow.java#L5) 与 [ModelBrowser.first](../../smarttubetv/src/main/java/dev/luma/youtubetv/ModelBrowser.java#L121) 控制列表窗口和末尾对齐。对应 Apple 的 ModelBrowser.windowStart 与 TVModelBrowser.list。
- [Android TV 页面布局与焦点检查](../android-tv-layout.md) 和 [模型窗口遍历](../../smarttubetv/verba-tests/ModelWindowChecks.java) 与原有字幕和配对测试分别执行。

## 0.3.5 新增和调整的方法

以下增量定位到 [14289fe](https://github.com/benjamin1108/VerbaTV/tree/14289fe1e57496a504d7a747b19fba20e2c22f3b)。与同名旧条目冲突时使用本节，完整变更和状态迁移见 [移植说明](android-to-tvos.md)。

### [CaptionRefiner](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/CaptionRefiner.java)

`now` 35 · `Job` 53 · `sameConfig` 68 · `save` 74 · `group` 81 · `restore` 91 · `context` 104 · `step` 110 · `accept` 159 · `permanent` 170 · `logFailure` 177 · `throttle` 185 · `throttled` 192 · `focus` 194 · `leave` 223 · `leave` 225 · `reset` 236 · `size` 243 · `pump` 245

### [CaptionTranslator](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/CaptionTranslator.java)

`Frame` 21 · `resumeReview` 39 · `leaveReview` 46 · `persistentNotice` 51 · `takeCompletion` 57 · `CaptionTranslator` 64 · `CaptionTranslator` 68 · `setTrack` 72 · `displayAt` 101 · `usingReview` 117 · `bufferedSpeech` 118 · `update` 121 · `schedule` 176 · `clear` 230 · `close` 236 · `now` 242 · `Track` 264 · `firstStartingAfter` 286 · `store` 296 · `failed` 303 · `status` 336

### [CaptionWindow](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/CaptionWindow.java)

`Line` 13 · `CaptionWindow` 24 · `started` 25 · `reviewing` 26 · `buffered` 27 · `at` 29 · `lead` 62

### [ModelBrowser](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/ModelBrowser.java)

`ModelBrowser` 38 · `text` 108 · `filter` 115 · `first` 121 · `draw` 123 · `choose` 155 · `done` 160 · `nextGroup` 165 · `listKey` 170 · `input` 191

### [ModelDirectory](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/ModelDirectory.java)

`CredentialsRejected` 37 · `DirectoryError` 41 · `fetch` 44 · `discover` 51 · `gemini` 78 · `dashScope` 103 · `allowsText` 132 · `contains` 136 · `compatible` 142 · `Catalog` 157 · `add` 159 · `sorted` 168 · `get` 180 · `checkCanceled` 217 · `cancel` 221

### [ModelInfo](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/ModelInfo.java)

`of` 20 · `ModelInfo` 24 · `join` 81 · `field` 87 · `contains` 94 · `readable` 101 · `family` 113 · `normalize` 126 · `filter` 127 · `custom` 141

### [NativeCaptions](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/NativeCaptions.java)

`NativeCaptions` 61 · `NativeCaptions` 65 · `onAccountChanged` 78 · `hasAiCaptions` 87 · `isAiCaptionsEnabled` 91 · `toggleAiCaptions` 95 · `setAiCaptionsEnabled` 102 · `select` 110 · `bind` 117 · `resume` 124 · `stop` 129 · `resetVideoState` 141 · `deactivate` 154 · `applyVisibilityState` 170 · `notifyStateChanged` 184 · `reload` 188 · `notice` 280 · `hideBanner` 293 · `asTracks` 301 · `fetch` 315 · `render` 335 · `setText` 376 · `close` 389

### [PairingSession](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/PairingSession.java)

`PairingSession` 16 · `hex` 24 · `left` 30 · `exhausted` 31 · `close` 32 · `submit` 34

### [PhoneDialog](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/PhoneDialog.java)

`PhoneDialog` 39 · `open` 76 · `tick` 115 · `verify` 130 · `received` 148 · `close` 156 · `dismiss` 169

### [PhoneIdentity](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/PhoneIdentity.java)

`address` 28 · `PhoneIdentity` 43 · `chooseServerAlias` 67 · `chooseEngineServerAlias` 70 · `getServerAliases` 73 · `getCertificateChain` 76 · `getPrivateKey` 79 · `getClientAliases` 80 · `chooseClientAlias` 81

### [PhonePage](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/PhonePage.java)

`render` 7 · `PhonePage` 48

### [PhoneServer](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/PhoneServer.java)

`PhoneServer` 24 · `url` 42 · `start` 43 · `listen` 45 · `serve` 61 · `request` 88 · `line` 118 · `close` 129

### [SettingsActivity](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/SettingsActivity.java)

`Field` 41 · `Draft` 69 · `current` 78 · `attachBaseContext` 98 · `onCreate` 104 · `onRetainNonConfigurationInstance` 145 · `buildPage` 147 · `actionListener` 242 · `switchTab` 254 · `paintTabs` 286 · `choices` 295 · `index` 308 · `step` 323 · `choose` 330 · `render` 349 · `explain` 365 · `open` 408 · `editKey` 420 · `clearCredential` 426 · `editKey` 436 · `browseModels` 442 · `fetchModels` 453 · `complete` 482 · `cancelRequest` 490 · `save` 498 · `dispatchKeyEvent` 533 · `onBackPressed` 557 · `onResume` 571 · `onStart` 576 · `onStop` 597 · `onDestroy` 604

### [SpeechCues](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/SpeechCues.java)

`Word` 22 · `prepare` 29 · `partialOverlap` 87 · `dedupeWords` 103 · `readable` 121 · `clean` 142 · `flush` 150

### [StudioDialogs](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/StudioDialogs.java)

`StudioDialogs` 44 · `Sheet` 53 · `add` 76 · `actions` 82 · `show` 102 · `showNested` 111 · `ask` 127 · `key` 132 · `waitFor` 209 · `choose` 222 · `picker` 226 · `getCount` 240 · `getItem` 241 · `getItemId` 242 · `getView` 244 · `onItemSelected` 298 · `onNothingSelected` 301 · `close` 324

### [TranslationService](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/TranslationService.java)

`translate` 31 · `translateBatch` 35 · `translate` 41 · `payload` 109 · `readResponse` 181 · `content` 193 · `decodeBatch` 214 · `decodeBatch` 218 · `ensureOpen` 241 · `close` 245 · `InvalidReply` 258 · `HttpError` 266 · `message` 280

### [TranslationSettings](https://github.com/benjamin1108/VerbaTV/blob/14289fe1e57496a504d7a747b19fba20e2c22f3b/smarttubetv/src/main/java/dev/luma/youtubetv/TranslationSettings.java)

`Provider` 36 · `fromLegacy` 41 · `TranslationSettings` 61 · `TranslationSettings` 65 · `withKey` 76 · `defaults` 80 · `Identity` 89 · `guest` 103 · `signed` 107 · `signed` 111 · `Profile` 136 · `active` 141 · `get` 143 · `put` 149 · `restore` 154 · `serialize` 171 · `save` 191 · `importGuest` 204 · `accountId` 226 · `requireAccount` 230 · `AccountChanged` 236 · `requireCurrent` 239 · `profile` 241 · `load` 254 · `isConfigured` 258 · `validateKey` 268 · `validateModel` 277 · `validModel` 281 · `authorize` 288 · `completionUrl` 300 · `clean` 323

## 0.3.4 完整基线

### [AddDevicePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/AddDevicePresenter.java)

`AddDevicePresenter` 20 · `instance` 25 · `unhold` 35 · `onViewDestroyed` 41 · `onViewInitialized` 47 · `onActionClicked` 52 · `updateDeviceCode` 58 · `start` 71

### [AppDialogPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/AppDialogPresenter.java)

`AppDialogPresenter` 41 · `instance` 47 · `onFinish` 61 · `clear` 67 · `backupData` 79 · `resetData` 88 · `onViewInitialized` 98 · `onViewDestroyed` 107 · `showDialog` 112 · `showDialog` 116 · `showDialog` 120 · `showDialog` 124 · `closeDialog` 140 · `goBack` 146 · `clearBackstack` 152 · `isDialogShown` 158 · `isCommentsDialogShown` 166 · `appendCategory` 170 · `appendRadioCategory` 174 · `appendCheckedCategory` 178 · `appendStringsCategory` 182 · `appendLongTextCategory` 186 · `appendChatCategory` 190 · `appendCommentsCategory` 194 · `appendSingleSwitch` 198 · `appendSingleButton` 202 · `showDialogMessage` 206 · `setCloseTimeoutMs` 216 · `setOnStart` 220 · `setOnFinish` 224 · `enableTransparent` 228 · `enableOverlay` 235 · `isTransparent` 239 · `isOverlay` 243 · `isComments` 247 · `enableExpandable` 260 · `setId` 264 · `getId` 268 · `isEmpty` 272 · `setupTimeout` 276 · `isTypeComments` 284

### [BrowsePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/BrowsePresenter.java)

`prepareHome` 92 · `BrowsePresenter` 103 · `instance` 123 · `unhold` 133 · `onViewInitialized` 138 · `onViewPaused` 156 · `onViewResumed` 165 · `refreshIfNeeded` 172 · `saveSelectedItems` 180 · `restoreSelectedItems` 192 · `initSectionMappings` 203 · `initSectionMapping` 212 · `initRowAndGridMapping` 242 · `initPinnedSections` 261 · `initPinnedCallbacks` 282 · `initSettingsGridMapping` 292 · `initLocalGridMapping` 296 · `getBlockedChannels` 301 · `updateSections` 315 · `refreshSections` 325 · `initPinnedData` 368 · `sortSections` 374 · `updateChannelSorting` 381 · `updatePlaylistsStyle` 401 · `updateCategoryType` 418 · `onViewDestroyed` 438 · `onVideoItemSelected` 448 · `onVideoItemClicked` 465 · `onVideoItemLongClicked` 483 · `onScrollEnd` 514 · `onSectionFocused` 526 · `onSectionLongPressed` 535 · `hasPendingActions` 540 · `isItemPinned` 544 · `moveSectionUp` 550 · `moveSectionDown` 556 · `renameSection` 562 · `renameSection` 568 · `enableAllSections` 573 · `enableSection` 586 · `pinItem` 596 · `pinItem` 616 · `appendToSections` 627 · `unpinItem` 633 · `refresh` 653 · `refresh` 657 · `updateRefreshTime` 664 · `updateCurrentSection` 668 · `updateSection` 679 · `updateSettingsGrid` 711 · `updateLocalGrid` 716 · `updateVideoRows` 725 · `updateVideoGrid` 731 · `updateVideoGrid` 735 · `updateVideoRows` 741 · `updateVideoGrid` 811 · `continueGroup` 861 · `continueGroup` 865 · `authCheck` 927 · `continueGroupIfNeeded` 953 · `continueGroupIfNeeded` 960 · `disposeActions` 966 · `updateChannelUploadsMultiGrid` 973 · `belongsToChannelUploadsMultiGrid` 981 · `belongsToChannelUploads` 985 · `getCurrentSection` 990 · `findSectionById` 994 · `findSectionIndex` 1010 · `findNearestSection` 1038 · `findNearestSection` 1048 · `filterHomeIfNeeded` 1069 · `moveToTopIfNeeded` 1091 · `createPinnedGridAction` 1099 · `createPinnedRowAction` 1107 · `isMultiGridChannelUploadsSection` 1114 · `isSettingsSection` 1118 · `isPlaylistsSection` 1122 · `isHomeSection` 1126 · `isHistorySection` 1130 · `isSubscriptionsSection` 1134 · `isPlaybackQueueSection` 1138 · `isPinnedSection` 1142 · `isPinnedId` 1146 · `isSection` 1150 · `selectSection` 1154 · `inForeground` 1180 · `isGridSection` 1184 · `onAccountChanged` 1189 · `getCurrentVideo` 1203 · `initPasswordSection` 1207 · `createPinnedMapping` 1217 · `createPinnedSection` 1225 · `enableRows` 1230 · `handleLoadError` 1234 · `appendLocalHistory` 1261

### [ChannelPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/ChannelPresenter.java)

`onChannelId` 42 · `onUploadsRow` 46 · `ChannelPresenter` 49 · `instance` 54 · `onViewInitialized` 65 · `onViewDestroyed` 81 · `onFinish` 87 · `onVideoItemSelected` 98 · `onVideoItemClicked` 103 · `onVideoItemLongClicked` 108 · `onScrollEnd` 113 · `hasPendingActions` 132 · `canOpenChannel` 136 · `openChannel` 144 · `openChannel` 149 · `getChannelId` 168 · `setChannelId` 172 · `getChannel` 176 · `setChannel` 180 · `disposeActions` 184 · `updateRows` 191 · `obtainChannelObservable` 208 · `updateRows` 212 · `continueGroup` 237 · `moveToTopIfNeeded` 284 · `moveToTop` 291 · `clear` 305 · `extractChannelId` 313 · `onSearchSettingsClicked` 360 · `onSearchSubmit` 395

### [ChannelUploadsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/ChannelUploadsPresenter.java)

`ChannelUploadsPresenter` 46 · `instance` 51 · `onViewInitialized` 62 · `onViewDestroyed` 69 · `onFinish` 75 · `onVideoItemSelected` 87 · `onVideoItemClicked` 92 · `onVideoItemLongClicked` 97 · `onScrollEnd` 108 · `hasPendingActions` 131 · `openChannel` 135 · `obtainGroup` 152 · `obtainGroup` 156 · `obtainUploadsObservable` 162 · `getChannel` 181 · `setChannel` 185 · `disposeActions` 189 · `continueGroup` 195 · `update` 235 · `update` 244 · `update` 262 · `update` 278 · `obtainGroup` 294 · `findPlaylistRow` 320 · `clear` 335 · `refresh` 345

### [DetailsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/DetailsPresenter.java)

`DetailsPresenter` 15 · `instance` 19 · `onViewInitialized` 30 · `openVideo` 34

### [GoogleSignInPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/GoogleSignInPresenter.java)

`GoogleSignInPresenter` 20 · `instance` 25 · `unhold` 35 · `onViewDestroyed` 41 · `onViewInitialized` 47 · `onActionClicked` 54 · `updateUserCode` 60 · `start` 84 · `start` 89

### [PlaybackPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/PlaybackPresenter.java)

`add` 45 · `PlaybackPresenter` 56 · `instance` 74 · `onViewInitialized` 85 · `initControllers` 91 · `openVideo` 96 · `openVideo` 103 · `openVideo` 115 · `getVideo` 134 · `isRunningInBackground` 138 · `isInPipMode` 147 · `isOverlayShown` 151 · `isPlaying` 155 · `isEngineBlocked` 159 · `isEngineInitialized` 163 · `forceFinish` 171 · `setPosition` 177 · `setPosition` 181 · `setView` 200 · `getPlayer` 212 · `getActivity` 216 · `getController` 221 · `onNewVideo` 234 · `onFinish` 241 · `onInit` 246 · `onMetadata` 251 · `onFormatInfo` 256 · `chainProcess` 264 · `process` 268 · `onViewCreated` 277 · `onViewDestroyed` 282 · `onViewPaused` 287 · `onViewResumed` 294 · `onSourceChanged` 305 · `onEngineInitialized` 310 · `onEngineReleased` 317 · `onEngineError` 324 · `onStreamsRefreshed` 329 · `onPlay` 334 · `onPause` 339 · `onPlayClicked` 344 · `onPauseClicked` 349 · `onSeekEnd` 354 · `onSeekPositionChanged` 359 · `onSpeedChanged` 364 · `onPlayEnd` 369 · `onBuffering` 374 · `onKeyDown` 379 · `onVideoLoaded` 384 · `onTickle` 389 · `onSuggestionItemClicked` 398 · `onSuggestionItemLongClicked` 403 · `onScrollEnd` 408 · `onPreviousClicked` 413 · `onNextClicked` 418 · `onTrackSelected` 423 · `onControlsShown` 428 · `onTrackChanged` 433 · `onButtonClicked` 438 · `onButtonLongClicked` 443

### [SearchPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/SearchPresenter.java)

`SearchPresenter` 48 · `instance` 53 · `onViewInitialized` 64 · `onViewDestroyed` 78 · `onFinish` 84 · `onVideoItemSelected` 97 · `onVideoItemClicked` 102 · `onVideoItemLongClicked` 111 · `onTagLongClicked` 119 · `appendRemoveSearchTagButton` 132 · `appendClearSearchHistoryButton` 140 · `hasPendingActions` 154 · `onSearch` 158 · `loadSearchResult` 171 · `continueGroup` 207 · `onScrollEnd` 246 · `startVoice` 264 · `startSearch` 268 · `startPlay` 272 · `getCurrentVideo` 276 · `startSearch` 280 · `startSearchInt` 289 · `onSearchSettingsClicked` 301 · `disposeActions` 309 · `showSettingsDialog` 320 · `appendFilterByDateCategory` 332 · `appendFilterByDurationCategory` 353 · `appendFilterByTypeCategory` 372 · `appendFilterByFeatureCategory` 392 · `appendSortByCategory` 410 · `forceFinish` 429 · `startPlayFirstVideo` 435 · `loadSearchResult` 450

### [SignInPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/SignInPresenter.java)

`SignInPresenter` 16 · `instance` 20 · `unhold` 30 · `onViewDestroyed` 35 · `onViewInitialized` 45 · `onActionClicked` 66 · `doWait` 72 · `isWaiting` 76 · `start` 80

### [SplashPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/SplashPresenter.java)

`process` 53 · `SplashPresenter` 56 · `instance` 60 · `unhold` 70 · `onViewInitialized` 78 · `runOnceTasks` 90 · `runPerInstanceTasks` 101 · `runPerViewTasks` 111 · `runAppInitTasks` 121 · `showAccountSelectionIfNeeded` 128 · `checkAccountPassword` 132 · `checkForUpdates` 142 · `initVideoStateService` 147 · `initStreamReminderService` 153 · `initGlobalPrefs` 164 · `initProxy` 174 · `enableHistoryIfNeeded` 183 · `getBridgePackageName` 192 · `initIntentChain` 196 · `applyNewIntent` 327 · `checkMasterPassword` 343 · `addToPlaybackQueue` 371 · `enablePlayerOnlyModeIfNeeded` 391 · `updateBadgeIcon` 401

### [WebBrowserPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/WebBrowserPresenter.java)

`WebBrowserPresenter` 13 · `instance` 17 · `unhold` 27 · `onViewInitialized` 32 · `loadUrl` 38

### [YTSignInPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/YTSignInPresenter.java)

`YTSignInPresenter` 25 · `instance` 30 · `unhold` 40 · `onViewDestroyed` 46 · `onViewInitialized` 52 · `onActionClicked` 59 · `updateUserCode` 65 · `start` 93 · `startOrSelectAccount` 98

### [BasePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/base/BasePresenter.java)

`BasePresenter` 50 · `setView` 55 · `getView` 62 · `setContext` 69 · `getContext` 84 · `onViewInitialized` 104 · `onViewDestroyed` 110 · `onViewPaused` 118 · `onViewResumed` 123 · `onFinish` 136 · `removeItem` 143 · `removeItemAuthor` 147 · `removeItem` 151 · `syncItem` 163 · `syncItem` 167 · `canViewBeSynced` 179 · `updateView` 187 · `enableSync` 205 · `enableScreenOffIfNeeded` 214 · `checkView` 240 · `getViewActivity` 247 · `getMainUIData` 265 · `getGeneralData` 269 · `getSearchData` 273 · `getSidebarService` 277 · `getCommentsService` 281 · `getContentService` 285 · `getSignInService` 289 · `getNotificationsService` 293 · `getMediaItemService` 297 · `getServiceManager` 301 · `getViewManager` 305 · `getTickleManager` 309 · `getPlaybackPresenter` 313 · `getPlayerTweaksData` 317 · `getScreensaverManager` 321

### [ATVBridgePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/ATVBridgePresenter.java)

`ATVBridgePresenter` 12 · `instance` 16 · `unhold` 26 · `getPackageName` 31 · `getPackageUrl` 36 · `getPackageSignatureHash` 41 · `checkLauncher` 46

### [AccountSelectionPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/AccountSelectionPresenter.java)

`AccountSelectionPresenter` 35 · `instance` 41 · `show` 51 · `show` 55 · `nextAccountOrDialog` 66 · `unhold` 70 · `createAndShowDialog` 74 · `appendAccountSelection` 86 · `nextAccountOrDialog` 119 · `selectAccount` 128 · `formatAccount` 140

### [AmazonBridgePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/AmazonBridgePresenter.java)

`AmazonBridgePresenter` 12 · `instance` 16 · `unhold` 26 · `getPackageName` 31 · `getPackageUrl` 36 · `getPackageSignatureHash` 41 · `checkLauncher` 46

### [AppUpdatePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/AppUpdatePresenter.java)

`AppUpdatePresenter` 30 · `instance` 37 · `unhold` 47 · `start` 51 · `onUpdateFound` 68 · `onUpdateError` 80 · `showUpdateDialog` 95 · `pinUpdateSection` 115 · `onAction` 123 · `getMessage` 129 · `getActionText` 136 · `createChangelogOptions` 142 · `createChangelog` 152

### [BootDialogPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/BootDialogPresenter.java)

`BootDialogPresenter` 14 · `instance` 18 · `start` 32 · `startUpdatePresenter` 36

### [BridgePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/BridgePresenter.java)

`onDownloadCompleted` 32 · `BridgePresenter` 45 · `start` 51 · `startDialog` 60 · `runBridgeInstaller` 78 · `isOldApkInstalled` 96 · `getPackageSignature` 102 · `downloadPackageFromUrl` 115 · `installBridgeFromPath` 122 · `onResult` 127 · `installBridgeIfNeeded` 135 · `getPackageName` 149 · `getPackageUrl` 150 · `getPackageSignatureHash` 151 · `checkLauncher` 152

### [QuickRestorePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/QuickRestorePresenter.java)

`QuickRestorePresenter` 15 · `instance` 19 · `unhold` 29 · `start` 33

### [StableRestorePresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/StableRestorePresenter.java)

`StableRestorePresenter` 17 · `instance` 21 · `unhold` 31 · `getPackageName` 36 · `getPackageUrl` 41 · `getPackageSignatureHash` 56 · `checkLauncher` 61 · `isSupported` 65

### [VideoActionPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/VideoActionPresenter.java)

`VideoActionPresenter` 17 · `instance` 21 · `apply` 25 · `startFistPlaylistItem` 50

### [BaseMenuPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/menu/BaseMenuPresenter.java)

`BaseMenuPresenter` 45 · `getVideo` 51 · `getSection` 52 · `getDialogPresenter` 53 · `getCallback` 54 · `closeDialog` 56 · `appendTogglePinVideoToSidebarButton` 63 · `togglePinToSidebar` 98 · `createPinnedPlaylist` 114 · `createPinnedChannel` 126 · `appendUnpinVideoFromSidebarButton` 138 · `appendUnpinSectionFromSidebarButton` 157 · `appendAccountSelectionButton` 176 · `appendSaveRemovePlaylistButton` 188 · `syncToggleSaveRemovePlaylist` 242 · `toggleSaveRemovePlaylist` 257 · `removePlaylist` 286 · `savePlaylist` 301 · `getFirstPlaylistId` 310 · `appendCreatePlaylistButton` 319 · `appendAddToNewPlaylistButton` 339 · `showCreatePlaylistDialog` 357 · `appendRenamePlaylistButton` 387 · `showRenamePlaylistDialog` 407 · `showRenamePlaylistDialogUploads` 415 · `showRenamePlaylistDialogSimple` 432 · `appendToggleHistoryButton` 459 · `appendClearHistoryButton` 486 · `appendUpdateCheckButton` 508 · `appendToggleExcludeFromContentBlockButton` 518 · `updateEnabledMenuItems` 532

### [ChannelUploadsMenuPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/menu/ChannelUploadsMenuPresenter.java)

`ChannelUploadsMenuPresenter` 31 · `instance` 39 · `getVideo` 44 · `getDialogPresenter` 49 · `getCallback` 54 · `showMenu` 58 · `showMenu` 63 · `prepareAndShowDialog` 75 · `appendOpenChannelUploadsButton` 86 · `appendOpenChannelButton` 95 · `appendUnsubscribeButton` 104 · `appendMarkAsWatched` 142 · `unsubscribe` 160

### [SectionMenuPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/menu/SectionMenuPresenter.java)

`SectionMenuPresenter` 42 · `instance` 49 · `getSection` 59 · `getDialogPresenter` 64 · `getCallback` 69 · `showMenu` 73 · `obtainPlaylistsAndShowDialogSigned` 86 · `prepareAndShowDialogSigned` 90 · `prepareAndShowDialogUnsigned` 121 · `appendRefreshButton` 148 · `appendMoveSectionButton` 167 · `appendRenameSectionButton` 189 · `appendReturnToBackgroundVideoButton` 214 · `appendMarkAllChannelsWatchedButton` 227 · `processNextChannel` 252 · `disposeActions` 268 · `updateEnabledMenuItems` 273 · `initMenuMapping` 289 · `appendContextMenuItem` 300

### [VideoMenuPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/dialogs/menu/VideoMenuPresenter.java)

`onItemAction` 98 · `MenuAction` 105 · `run` 110 · `isAuth` 114 · `VideoMenuPresenter` 119 · `instance` 129 · `getVideo` 134 · `getDialogPresenter` 139 · `getCallback` 144 · `showMenu` 148 · `showMenu` 153 · `bootstrapPrepareAndShowDialogSigned` 164 · `prepareAndShowDialogSigned` 181 · `prepareAndShowDialogUnsigned` 202 · `appendAddToWatchLaterButton` 222 · `appendAddToPlaylistButton` 241 · `appendAddToRecentPlaylistButton` 257 · `isAddToRecentPlaylistButtonEnabled` 272 · `appendSimpleAddToRecentPlaylistButton` 276 · `appendOpenChannelButton` 297 · `appendOpenPlaylistButton` 315 · `appendOpenChannelUploadsButton` 334 · `appendNotInterestedButton` 343 · `onSelect` 357 · `onLongPress` 362 · `markAsNotInterested` 368 · `markAsNotInterested` 384 · `removeSuggestedItemAndClose` 421 · `appendNotRecommendChannelButton` 430 · `markAsNotRecommendChannel` 459 · `appendBlockChannelButton` 479 · `showHideBlockedChannelsSection` 516 · `appendRemoveFromHistoryButton` 524 · `onRemoveFromHistoryDone` 547 · `appendRemoveFromSubscriptionsButton` 557 · `appendRemoveFromNotificationsButton` 584 · `appendMarkAsWatchedButton` 603 · `appendShareLinkButton` 618 · `appendShareQRLinkButton` 626 · `appendShareEmbedLinkButton` 634 · `appendOpenDescriptionButton` 642 · `appendOpenCommentsButton` 674 · `appendPlayVideoButton` 695 · `appendPlayVideoIncognitoButton` 709 · `appendPlayFromStartButton` 724 · `showLongTextDialog` 740 · `appendSubscribeButton` 745 · `appendReturnToBackgroundVideoButton` 763 · `appendAddToPlaybackQueueButton` 776 · `appendRemoveFromPlaybackQueueButton` 811 · `appendPlayNextButton` 844 · `appendShowPlaybackQueueButton` 877 · `appendPlaylistOrderButton` 894 · `appendStreamReminderButton` 912 · `addRemoveFromPlaylist` 934 · `toggleSubscribe` 979 · `toggleSubscribe` 1001 · `updateEnabledMenuItems` 1023 · `initMenuMapping` 1057 · `appendContextMenuItem` 1103

### [Presenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/interfaces/Presenter.java)

`setView` 6 · `getView` 7 · `setContext` 8 · `getContext` 9 · `onViewInitialized` 10 · `onViewDestroyed` 11 · `onViewPaused` 12 · `onViewResumed` 13 · `onFinish` 14

### [SectionPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/interfaces/SectionPresenter.java)

`onSectionFocused` 4 · `onSectionLongPressed` 5

### [VideoGroupPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/interfaces/VideoGroupPresenter.java)

`onVideoItemSelected` 6 · `onVideoItemClicked` 7 · `onVideoItemLongClicked` 8 · `onScrollEnd` 9 · `hasPendingActions` 10

### [AboutSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/AboutSettingsPresenter.java)

`AboutSettingsPresenter` 28 · `instance` 34 · `show` 38 · `appendAutoUpdateSwitch` 66 · `appendUpdateCheckButton` 87 · `appendUpdateChangelogButton` 95 · `appendLinks` 115 · `appendDonation` 130 · `appendUpdateSource` 146 · `appendFeedback` 169 · `appendInstallBridge` 185 · `startBridgePresenter` 193

### [AboutSimpleSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/AboutSimpleSettingsPresenter.java)

`AboutSimpleSettingsPresenter` 20 · `instance` 26 · `show` 30 · `appendAutoUpdateSwitch` 57 · `appendUpdateCheckButton` 63 · `appendInstallBridge` 71 · `startBridgePresenter` 79

### [AccountSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/AccountSettingsPresenter.java)

`AccountSettingsPresenter` 36 · `instance` 41 · `unhold` 51 · `show` 55 · `fetchImagesAndShowDialog` 59 · `createAndShowDialog` 65 · `appendSelectAccountSection` 82 · `appendSignOutSection` 119 · `appendSignInButton` 145 · `appendSelectAccountOnBoot` 150 · `appendProtectAccountWithPassword` 156 · `appendSeparateSettings` 166 · `getFullName` 175 · `getSimpleName` 187 · `removeAccount` 191 · `showAddPasswordDialog` 196 · `showRemovePasswordDialog` 210 · `showCheckPasswordDialog` 233

### [AutoFrameRateSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/AutoFrameRateSettingsPresenter.java)

`AutoFrameRateSettingsPresenter` 14 · `instance` 19 · `show` 23 · `show` 27 · `appendAutoFrameRateCategory` 37 · `appendAutoFrameRatePauseCategory` 42 · `appendAutoFrameRateModesCategory` 47

### [BackupSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/BackupSettingsPresenter.java)

`BackupSettingsPresenter` 34 · `instance` 41 · `unhold` 51 · `hasInstance` 55 · `show` 59 · `showLocalRestoreDialogApi30` 63 · `createAndShowDialog` 69 · `appendGDriveBackupCategory` 78 · `appendGDriveRestoreSettings` 90 · `appendGDriveBackupSettings` 94 · `appendLocalAutoBackupOption` 98 · `appendGDriveAutoBackupButton` 130 · `appendGDriveMiscButtons` 160 · `appendLocalBackupCategory` 171 · `appendLocalBackupRestoreOptions` 180 · `appendSubscriptionsBackupButton` 208 · `showLocalRestoreDialog` 212 · `showLocalRestoreSelectorDialog` 220

### [DeArrowSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/DeArrowSettingsPresenter.java)

`DeArrowSettingsPresenter` 22 · `instance` 28 · `show` 32 · `show` 42 · `appendThumbQuality` 46 · `appendSwitches` 63 · `appendLinks` 89 · `appendDeArrowSwitch` 100

### [GeneralSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/GeneralSettingsPresenter.java)

`GeneralSettingsPresenter` 60 · `instance` 71 · `show` 75 · `appendEnabledSections` 93 · `appendHideContent` 114 · `appendContextMenuItemsCategory` 187 · `appendContextMenuSortingCategory` 212 · `showMenuItemOrderDialog` 231 · `appendBootToSection` 273 · `appendAppExitCategory` 305 · `appendBackgroundPlaybackCategory` 320 · `appendKeyRemappingCategory` 325 · `appendScreenDimmingCategory` 463 · `appendScreenDimmingAmountCategory` 472 · `appendScreenDimmingTimeoutCategory` 495 · `appendHistoryCategory` 546 · `appendMiscCategory` 562 · `appendNetworkCategory` 644 · `appendProxyManager` 661 · `appendConscrypt` 682 · `appendNetworkErrorFixing` 692 · `appendDNSCategory` 699 · `appendNetworkEngineCategory` 734 · `enableChildMode` 739 · `showPasswordDialog` 783 · `showMasterPasswordDialog` 805 · `getMenuNames` 827

### [LanguageSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/LanguageSettingsPresenter.java)

`LanguageSettingsPresenter` 30 · `instance` 35 · `show` 39 · `appendLanguageCategory` 48 · `appendCountryCategory` 74 · `getSupportedLanguages` 104 · `getSupportedCountries` 111

### [MainUISettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/MainUISettingsPresenter.java)

`MainUISettingsPresenter` 36 · `instance` 44 · `show` 48 · `appendTopButtonsCategory` 72 · `appendColorScheme` 91 · `fromColorSchemes` 97 · `appendCardPreviews` 113 · `appendCardStyle` 128 · `appendCardTitleLines` 165 · `appendThumbSource` 177 · `appendChannelSortingCategory` 194 · `appendPlaylistsCategoryStyle` 210 · `appendScaleUI` 225 · `appendCardTextScrollSpeed` 240 · `appendVideoGridScale` 252 · `appendTimeFormatCategory` 267 · `appendMiscCategory` 289

### [PlayerSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/PlayerSettingsPresenter.java)

`PlayerSettingsPresenter` 45 · `instance` 55 · `show` 59 · `appendOKButtonCategory` 89 · `appendUIAutoHideCategory` 116 · `appendVideoBufferCategory` 135 · `appendVideoPresetsCategory` 140 · `appendVideoZoomCategory` 145 · `appendAudioLanguageCategory` 150 · `appendAudioDelayCategory` 155 · `appendMasterVolumeCategory` 160 · `appendSeekingPreviewCategory` 165 · `appendRememberSpeedCategory` 181 · `appendVideoSpeedCategory` 187 · `appendScreenOffTimeoutCategory` 197 · `appendPlayerButtonsCategory` 203 · `appendSeekTypeCategory` 247 · `appendEndingTimeCategory` 274 · `appendPixelRatioCategory` 301 · `appendPlaybackModeCategory` 323 · `appendNetworkEngineCategory` 328 · `appendPlayerExitCategory` 333 · `appendSleepTimerCategory` 347 · `appendMiscCategory` 352 · `appendDeveloperCategory` 499

### [RemoteControlSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/RemoteControlSettingsPresenter.java)

`RemoteControlSettingsPresenter` 31 · `instance` 38 · `unhold` 48 · `show` 52 · `createAndShowDialog` 56 · `appendDeviceLinkSwitch` 68 · `appendDialSwitch` 85 · `appendAddDeviceButton` 100 · `appendRemoveAllDevicesButton` 126 · `appendMiscCategory` 145

### [SearchSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/SearchSettingsPresenter.java)

`SearchSettingsPresenter` 20 · `instance` 26 · `show` 30 · `appendSpeechRecognizerCategory` 43 · `appendMiscCategory` 58

### [SponsorBlockSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/SponsorBlockSettingsPresenter.java)

`SponsorBlockSettingsPresenter` 28 · `instance` 33 · `show` 37 · `show` 51 · `appendSponsorBlockSwitch` 55 · `appendActionsCategory` 76 · `appendColorMarkersCategory` 111 · `appendIgnoreShortSegmentsCategory` 129 · `appendLinks` 134 · `appendMiscCategory` 145 · `appendExcludeChannelButton` 164 · `getColoredString` 174

### [SubtitleSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/SubtitleSettingsPresenter.java)

`SubtitleSettingsPresenter` 16 · `instance` 21 · `show` 25 · `appendSubtitleStyleCategory` 67 · `appendSubtitleSizeCategory` 72 · `appendSubtitlePositionCategory` 77 · `appendMoreSubtitlesSwitch` 82

### [UIScaleSettingsPresenter](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/settings/UIScaleSettingsPresenter.java)

`UIScaleSettingsPresenter` 26 · `instance` 31 · `show` 35 · `appendVideoGridScale` 44 · `appendScaleUI` 56

### [BasePlayerController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/BasePlayerController.java)

`setMainController` 79 · `getMainController` 83 · `getController` 87 · `getPlayer` 92 · `getVideo` 97 · `setAltContext` 101 · `getContext` 105 · `getActivity` 109 · `onInit` 114 · `onNewVideo` 119 · `onSuggestionItemClicked` 124 · `onSuggestionItemLongClicked` 129 · `onScrollEnd` 134 · `onPreviousClicked` 139 · `onNextClicked` 145 · `onViewCreated` 151 · `onViewDestroyed` 156 · `onViewPaused` 161 · `onViewResumed` 166 · `onFinish` 171 · `onSourceChanged` 176 · `onVideoLoaded` 181 · `onEngineInitialized` 186 · `onEngineReleased` 191 · `onEngineError` 196 · `onStreamsRefreshed` 201 · `onPlay` 206 · `onPause` 211 · `onPlayClicked` 216 · `onPauseClicked` 221 · `onSeekEnd` 226 · `onSeekPositionChanged` 231 · `onSpeedChanged` 236 · `onPlayEnd` 241 · `onBuffering` 246 · `onControlsShown` 251 · `onKeyDown` 256 · `onTrackSelected` 262 · `onTrackChanged` 267 · `onButtonClicked` 272 · `onButtonLongClicked` 277 · `onTickle` 282 · `onMetadata` 287 · `onFormatInfo` 292 · `getPlayerData` 296 · `getGeneralData` 300 · `getMediaServiceData` 304 · `getPlayerTweaksData` 308 · `getRemoteControlData` 312 · `getStateService` 316 · `getSponsorBlockData` 320 · `getSearchData` 324 · `getMainUIData` 328 · `getServiceManager` 332 · `getViewManager` 336 · `getAppDialogPresenter` 340 · `getCommentsService` 344 · `getContentService` 348 · `getSignInService` 352 · `getNotificationsService` 356 · `getMediaItemService` 360 · `getSearchPresenter` 364 · `getPlaybackPresenter` 368 · `isEmbedPlayer` 372 · `isEmbedMuted` 376 · `getScreensaverManager` 380 · `fitVideoIntoDialog` 389

### [AutoFrameRateController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/AutoFrameRateController.java)

`AutoFrameRateController` 49 · `onInit` 57 · `onViewResumed` 64 · `onVideoLoaded` 74 · `onModeStart` 83 · `onModeError` 102 · `onModeCancel` 117 · `onEngineReleased` 122 · `applyAfrStopDelayed` 128 · `applyAfrStop` 132 · `onFpsCorrectionClick` 137 · `onResolutionSwitchClick` 141 · `onDoubleRefreshRateClick` 145 · `onSkip24RateClick` 149 · `applyAfrWrapper` 153 · `applyAfrDelayed` 162 · `applyAfr` 166 · `restoreAfr` 181 · `applyAfr` 188 · `maybePausePlayback` 202 · `savePlayback` 217 · `restorePlayback` 225 · `addUiOptions` 238 · `createAutoFrameRateCategory` 276 · `createAutoFrameRateCategory` 280 · `createAutoFrameRatePauseCategory` 332 · `createAutoFrameRateModesCategory` 351 · `skipAfr` 368 · `isSkipShortsPrefs` 377

### [ChatController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/ChatController.java)

`onInit` 33 · `onMetadata` 38 · `openLiveChat` 54 · `onButtonClicked` 81 · `onButtonLongClicked` 90 · `onEngineReleased` 128 · `onFinish` 133 · `disposeActions` 137 · `checkItem` 144 · `enableLiveChat` 160 · `placeChatLeft` 173 · `isChatPlacedLeft` 181

### [CommentsController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/CommentsController.java)

`CommentsController` 33 · `CommentsController` 36 · `onMetadata` 43 · `openCommentsDialog` 53 · `onLoadMore` 72 · `onStart` 81 · `onCommentClicked` 91 · `onLoadMore` 98 · `onStart` 103 · `onCommentLongClicked` 108 · `onCommentLongClicked` 117 · `onFinish` 122 · `onButtonClicked` 134 · `onEngineReleased` 147 · `onFinish` 153 · `disposeActions` 157 · `loadComments` 161 · `showDialog` 174 · `toggleLike` 187 · `MyCommentItem` 209 · `getId` 225 · `getMessage` 230 · `getAuthorName` 235 · `getAuthorPhoto` 240 · `getPublishedDate` 245 · `getNestedCommentsKey` 250 · `isLiked` 255 · `setLiked` 259 · `getLikeCount` 278 · `getReplyCount` 283 · `isEmpty` 288 · `from` 292

### [ErrorFixerController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/ErrorFixerController.java)

`onInit` 38 · `onEngineError` 43 · `onTickle` 51 · `handleTickleErrorsIfNeeded` 55 · `onLongBuffering` 65 · `onBuffering` 119 · `onSeekEnd` 124 · `onPlay` 132 · `onPause` 138 · `onNewVideo` 143 · `onFinish` 148 · `onEngineReleased` 153 · `runEngineErrorAction` 157 · `applySabrErrorAction` 182 · `checkAttempts` 210 · `applyEngineErrorAction` 220 · `getErrorTitle` 326 · `runFormatErrorAction` 376 · `enableFasterDataSource` 418 · `isFasterDataSourceEnabled` 429 · `switchNextEngine` 434 · `getNextEngine` 438 · `isSubtitlesEnabled` 446 · `disableSubtitles` 450 · `isStreamEnded` 455 · `isVideoNearEnd` 464 · `isOfflineVideo` 473 · `lowerVideoQuality` 485 · `handleUnthrownErrors` 513

### [HQDialogController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/HQDialogController.java)

`onInit` 30 · `onViewResumed` 35 · `onButtonClicked` 40 · `onHighQualityClicked` 46 · `addQualityCategories` 66 · `selectFormatOption` 89 · `persistFormat` 113 · `addVideoBufferCategory` 125 · `addAudioDelayCategory` 133 · `addPitchEffectCategory` 141 · `addSleepTimerCategory` 145 · `addAudioLanguage` 149 · `addNetworkEngine` 157 · `onDialogHide` 165 · `addPresetsCategory` 192 · `addVideoZoomCategory` 212 · `removeCategoryInt` 227 · `addCategoryInt` 231 · `removeCategory` 235 · `addCategory` 239 · `addOnDialogHide` 243 · `removeOnDialogHide` 247 · `appendOptions` 251

### [PlayerUIController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/PlayerUIController.java)

`PlayerUIController` 88 · `onInit` 96 · `onNewVideo` 109 · `onControlsShown` 119 · `onKeyDown` 128 · `onSubtitleClicked` 150 · `onSubtitleLongClicked` 195 · `onPlaylistAddClicked` 266 · `onDebugInfoClicked` 278 · `onEngineInitialized` 290 · `onVideoLoaded` 312 · `onSeekEnd` 322 · `onViewResumed` 331 · `onViewPaused` 349 · `resetButtonStates` 359 · `onEngineReleased` 376 · `onMetadata` 384 · `onSuggestionItemLongClicked` 406 · `onDislikeClicked` 441 · `onLikeClicked` 467 · `onSeekInterval` 494 · `onVideoInfoClicked` 504 · `onShareLink` 534 · `onSearchClicked` 553 · `onVideoZoom` 558 · `onPipClicked` 583 · `onButtonClicked` 594 · `onButtonLongClicked` 645 · `disableUiAutoHideTimeout` 661 · `enableUiAutoHideTimeout` 666 · `disableSuggestionsResetTimeout` 674 · `enableSuggestionsResetTimeout` 679 · `disposeTimeouts` 687 · `callMediaItemObservable` 692 · `handleBackKey` 705 · `handleMenuKey` 729 · `handleConfirmKey` 744 · `handleStopKey` 773 · `handleNumKeys` 784 · `handlePlayPauseKey` 798 · `handleLeftRightSkip` 808 · `handleUpDownSkip` 828 · `handleUpSkip` 848 · `call` 863 · `setPlaylistAddButtonStateCached` 866 · `setPlaylistAddButtonState` 884 · `setSubtitleButtonState` 900 · `startTempBackgroundMode` 911 · `isSubtitleSelected` 919 · `isSubtitleEnabled` 942 · `enableSubtitleForChannel` 946 · `getChannelId` 959 · `applyScreenOff` 963 · `applyScreenOffTimeout` 985 · `prepareScreenOff` 996 · `onRotate` 1012 · `onFlip` 1024 · `onSubscribe` 1036 · `applySoundOff` 1056 · `applySoundOffButtonState` 1073 · `applyAfr` 1080 · `applyRepeatMode` 1090 · `showPlaybackModeDialog` 1101 · `getNextRepeatMode` 1116 · `reorderSubtitles` 1123 · `showNotificationsDialog` 1146 · `showScreenOffDialog` 1169 · `showSoundOffDialog` 1188 · `openChannel` 1204 · `showDebugInfo` 1209

### [RemoteController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/RemoteController.java)

`RemoteController` 47 · `onDataChange` 57 · `onNewVideo` 62 · `onInit` 70 · `onViewResumed` 75 · `onVideoLoaded` 80 · `onPlay` 97 · `onPause` 102 · `onPlayEnd` 107 · `onTrackSelected` 122 · `onEngineReleased` 134 · `onFinish` 142 · `postStartPlaying` 147 · `postStartPlaying` 165 · `postState` 177 · `postVolumeChange` 189 · `postSubtitleChange` 201 · `postPlayState` 212 · `postSeek` 220 · `postIdle` 224 · `tryListening` 228 · `startListening` 236 · `startListeningInt` 244 · `stopListening` 266 · `processCommand` 272 · `openNewVideo` 521 · `movePlayerToForeground` 534 · `registerVolumeObserver` 543 · `onChange` 550 · `unregisterVolumeObserver` 561 · `isConnectedBefore` 568 · `isRemoteDisabled` 572

### [SabrRefresherController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/SabrRefresherController.java)

`onInit` 110 · `onNewVideo` 115 · `onEngineInitialized` 120 · `onEngineReleased` 130 · `onPlay` 140 · `onStreamsRefreshed` 177 · `refreshStreamsWhilePlaying` 188 · `scheduleStreamsRefresh` 205 · `isStreamsToRefresh` 226 · `refreshStreams` 240 · `setStreamsExpireTime` 255 · `fetchStreams` 262 · `onStreamsRefreshed` 269 · `onKeyDown` 304 · `deferRestartForKeys` 316 · `onFormatInfo` 334 · `getFormatClient` 370 · `isFormatOfVideo` 377 · `getClientName` 384 · `describeHeadProbe` 434 · `isAt` 447 · `reloadVideo` 516 · `disposeActions` 527 · `isEnded` 536 · `stopEndedLive` 543 · `onPlayClicked` 560 · `applyAspectRatio` 575 · `isSabrProtocol` 594

### [SponsorBlockController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/SponsorBlockController.java)

`from` 49 · `from` 66 · `toString` 76 · `onInit` 82 · `onNewVideo` 88 · `onVideoLoaded` 96 · `onMetadata` 112 · `onEngineReleased` 126 · `onButtonClicked` 131 · `onButtonLongClicked` 154 · `checkVideo` 164 · `updateSponsorSegmentsAndWatch` 169 · `startSponsorWatcher` 192 · `disposeActions` 214 · `skipSegment` 224 · `isPositionInsideSegment` 247 · `simpleSkip` 260 · `messageSkip` 269 · `confirmSkip` 280 · `toSeekBarSegments` 313 · `setPositionMs` 340 · `findMatchedSegments` 350 · `applyActions` 382 · `closeTransparentDialog` 414 · `isChannelExcluded` 422

### [SuggestionsController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/SuggestionsController.java)

`onVideoGroup` 55 · `onMetadata` 59 · `onInit` 63 · `onNewVideo` 70 · `onVideoLoaded` 82 · `onEngineReleased` 93 · `onFinish` 98 · `onScrollEnd` 103 · `onSuggestionItemClicked` 115 · `onControlsShown` 120 · `onSeekEnd` 129 · `onSeekPositionChanged` 142 · `onNextChapter` 148 · `onTickle` 161 · `updateLiveDescription` 165 · `continueGroup` 179 · `continueGroup` 183 · `continueGroup` 187 · `syncCurrentVideo` 234 · `loadSuggestions` 247 · `loadMetadata` 256 · `getNext` 287 · `getPrevious` 311 · `getPreviousFromGroup` 330 · `clearSuggestionsIfNeeded` 355 · `updateSuggestions` 366 · `appendSuggestions` 375 · `mergePlaybackAndRemoteQueueIfNeeded` 445 · `mergeUserAndRemoteQueue` 466 · `appendPlaybackQueueIfNeeded` 477 · `appendRemoteQueueIfNeeded` 495 · `addChapterMarkersIfNeeded` 522 · `appendChapterSuggestionsIfNeeded` 530 · `startChapterNotificationServiceIfNeeded` 540 · `startChapterNotificationServiceIfNeededInt` 546 · `appendChaptersIfNeeded` 569 · `appendSectionPlaylistIfNeeded` 578 · `markAsQueueIfNeeded` 599 · `focusCurrentChapter` 607 · `updateSeekPreviewTitle` 626 · `toSeekBarSegments` 638 · `continueGroupIfNeeded` 666 · `focusAndContinueIfNeeded` 676 · `focusAndContinueIfNeeded` 680 · `findNextSectionVideoIfNeeded` 712 · `findRandomSectionVideo` 722 · `findNextSectionVideo` 743 · `showChapterDialog` 780 · `getNextChapter` 817 · `getCurrentChapter` 832 · `getCurrentChapter` 840 · `callListener` 859 · `disposeActions` 865 · `appendDislikes` 874

### [VideoLoaderController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/VideoLoaderController.java)

`VideoLoaderController` 69 · `onInit` 74 · `onNewVideo` 80 · `onEngineInitialized` 111 · `onEngineReleased` 122 · `onVideoLoaded` 128 · `onPreviousClicked` 143 · `onNextClicked` 150 · `loadPrevious` 160 · `loadNext` 172 · `onPlayEnd` 191 · `onSuggestionItemClicked` 206 · `onKeyDown` 214 · `loadVideo` 223 · `loadSuggestions` 235 · `waitMetadataSync` 247 · `loadFormatInfo` 267 · `processFormatInfo` 285 · `callListener` 358 · `reloadVideo` 364 · `loadNextVideo` 375 · `restartEngine` 386 · `openVideoInt` 393 · `isActionsRunning` 410 · `disposeActions` 414 · `restartEngine` 420 · `reloadVideo` 424 · `applyPlaybackMode` 428 · `stopPlayback` 501 · `restartPlaylistIfNeeded` 511 · `acceptAdaptiveFormats` 526 · `preferSabrLive` 546 · `acceptDashLive` 550 · `onMetadata` 559 · `initRandomNext` 563 · `getPlaybackMode` 611 · `applyAspectRatio` 626 · `preloadNextVideoIfNeeded` 645 · `takeFormatInfoObserve` 658

### [VideoStateController](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/models/playback/controllers/VideoStateController.java)

`onInit` 45 · `onNewVideo` 54 · `onPreviousClicked` 87 · `onNextClicked` 101 · `onSuggestionItemClicked` 117 · `onEngineInitialized` 124 · `onEngineReleased` 132 · `onKeyDown` 145 · `onTickle` 157 · `checkSleepTimer` 170 · `onMetadata` 186 · `onSeekPositionChanged` 200 · `onEngineError` 207 · `onVideoLoaded` 219 · `onPlay` 234 · `onPause` 246 · `onTrackSelected` 254 · `onPlayEnd` 276 · `onBuffering` 284 · `onSourceChanged` 295 · `onSpeedChanged` 301 · `onButtonClicked` 310 · `onButtonLongClicked` 317 · `onSpeedClicked` 323 · `onSpeedLongClicked` 347 · `onFinish` 365 · `clearStateOfNextVideo` 369 · `resetPositionIfNeeded` 378 · `resetGlobalSpeedIfNeeded` 411 · `resetPosition` 417 · `enableIncognitoIfNeeded` 434 · `restoreVideoFormat` 447 · `restoreAudioFormat` 459 · `restoreSubtitleFormat` 467 · `saveState` 482 · `restoreState` 496 · `savePosition` 519 · `restorePosition` 549 · `updateHistory` 587 · `restorePendingPosition` 602 · `restoreSpeedAndPositionIfNeeded` 615 · `blockPlay` 642 · `isPlayEnabled` 646 · `setPlayEnabled` 650 · `restoreVolume` 655 · `restorePitch` 679 · `restoreFormats` 687 · `showHideScreensaver` 695 · `isMusicVideo` 710 · `isStateOutdated` 726 · `syncWithPlaylists` 742 · `isLiveEnd` 758 · `getLiveThresholdMs` 766 · `getLiveBufferMs` 770 · `isMutedEmbed` 774 · `isBeginEmbed` 778 · `trySeekToLiveEdge` 783 · `shouldRestoreLiveEdge` 793 · `initRestoreLiveEdge` 797 · `isBehindLiveEdge` 803 · `isNearLiveEdge` 807

### [AccountsData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/AccountsData.java)

`PasswordItem` 28 · `fromString` 33 · `toString` 45 · `AccountsData` 50 · `instance` 57 · `selectAccountOnBoot` 65 · `isSelectAccountOnBootEnabled` 70 · `setAccountPassword` 74 · `getAccountPassword` 80 · `isPasswordAccepted` 90 · `setPasswordAccepted` 94 · `restoreState` 98 · `persistState` 116 · `getAccountName` 122 · `onAccountChanged` 128

### [BlockedChannelData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/BlockedChannelData.java)

`Channel` 38 · `fromString` 43 · `toString` 55 · `onChanged` 61 · `BlockedChannelData` 64 · `instance` 70 · `addChannel` 81 · `removeChannel` 95 · `containsChannel` 109 · `matches` 124 · `normalizeName` 136 · `removeMatchingChannels` 146 · `replaceChannel` 156 · `getChannelIdsWithNames` 166 · `getChannelCount` 181 · `isEmpty` 185 · `clear` 192 · `restoreState` 197 · `restoreOldData` 212 · `persistNow` 225 · `persistState` 229 · `persistStateInt` 233 · `addListener` 239 · `removeListener` 245 · `notifyListeners` 249 · `onProfileChanged` 256

### [DeArrowData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/DeArrowData.java)

`DeArrowData` 10 · `instance` 14 · `isDeArrowEnabled` 22 · `setDeArrowEnabled` 26 · `isReplaceTitlesEnabled` 30 · `setReplaceTitlesEnabled` 34 · `isReplaceThumbnailsEnabled` 38 · `setReplaceThumbnailsEnabled` 42

### [GeneralData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/GeneralData.java)

`GeneralData` 91 · `instance` 97 · `getBackupZipName` 105 · `setBackupZipName` 109 · `getAppExitShortcut` 114 · `setAppExitShortcut` 118 · `getPlayerExitShortcut` 123 · `setPlayerExitShortcut` 127 · `getSearchExitShortcut` 132 · `setSearchExitShortcut` 136 · `isReturnToLauncherEnabled` 141 · `setReturnToLauncherEnabled` 145 · `getBackgroundPlaybackShortcut` 150 · `setBackgroundPlaybackShortcut` 154 · `getOldPinnedItems` 159 · `isRememberSubscriptionsPositionEnabled` 163 · `setRememberSubscriptionsPositionEnabled` 167 · `isRememberPinnedPositionEnabled` 172 · `setRememberPinnedPositionEnabled` 176 · `isHideWatchedFromNotificationsEnabled` 181 · `setHideWatchedFromNotificationsEnabled` 185 · `isScreensaverDisabled` 190 · `setScreensaverDisabled` 194 · `isRemapNumbersToSpeedEnabled` 199 · `setRemapNumbersToSpeedEnabled` 203 · `isRemapDpadLeftToVolumeEnabled` 208 · `setRemapDpadLeftToVolumeEnabled` 212 · `resetDpadLeftRightSettings` 218 · `isRemapPlayToOKEnabled` 223 · `setRemapPlayToOKEnabled` 227 · `getScreensaverTimeoutMs` 232 · `setScreensaverTimeoutMs` 236 · `getScreensaverDimmingPercents` 241 · `setScreensaverDimmingPercents` 245 · `is24HourLocaleEnabled` 250 · `set24HourLocaleEnabled` 254 · `isProxyEnabled` 258 · `setProxyEnabled` 262 · `isVPNEnabled` 267 · `setVPNEnabled` 271 · `isBridgeCheckEnabled` 276 · `setBridgeCheckEnabled` 280 · `isOkButtonLongPressDisabled` 285 · `setOkButtonLongPressDisabled` 289 · `getLastPlaylistId` 294 · `setLastPlaylistId` 298 · `getLastPlaylistTitle` 303 · `setLastPlaylistTitle` 307 · `getPlaylistOrder` 312 · `setPlaylistOrder` 317 · `getPendingStreams` 326 · `containsPendingStream` 330 · `addPendingStream` 338 · `removePendingStream` 347 · `isGlobalClockEnabled` 356 · `setGlobalClockEnabled` 360 · `getSettingsPassword` 365 · `setSettingsPassword` 369 · `getMasterPassword` 375 · `setMasterPassword` 379 · `isChildModeEnabled` 385 · `setChildModeEnabled` 389 · `getHistoryState` 395 · `setHistoryState` 399 · `isAltAppIconEnabled` 405 · `setAltAppIconEnabled` 409 · `getVersionCode` 415 · `setVersionCode` 419 · `isSelectChannelSectionEnabled` 425 · `setSelectChannelSectionEnabled` 429 · `isOldUpdateNotificationsEnabled` 435 · `setOldUpdateNotificationsEnabled` 439 · `isFullscreenModeEnabled` 444 · `setFullscreenModeEnabled` 452 · `getSelectedItem` 457 · `setSelectedItem` 461 · `removeSelectedItem` 471 · `getChangelog` 475 · `setChangelog` 479 · `isFirstUseTooltipEnabled` 484 · `setFirstUseTooltipEnabled` 488 · `isDeviceSpecificBackupEnabled` 493 · `setDeviceSpecificBackupEnabled` 497 · `getGDriveBackupFreqDays` 502 · `setGDriveBackupFreqDays` 506 · `getLocalDriveBackupFreqDays` 511 · `setLocalDriveBackupFreqDays` 515 · `isRemapSToSpeedToggleEnabled` 520 · `setRemapSToSpeedToggleEnabled` 524 · `getDpadUpDownAction` 529 · `setDpadUpDownAction` 533 · `getNextPreviousAction` 538 · `setNextPreviousAction` 542 · `getFastForwardRewindAction` 547 · `setFastForwardRewindAction` 551 · `getPageUpDownAction` 556 · `setPageUpDownAction` 560 · `getChannelUpDownAction` 565 · `setChannelUpDownAction` 569 · `restoreState` 578 · `persistNow` 661 · `persistState` 665 · `persistStateInt` 669 · `onProfileChanged` 688

### [MainUIData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/MainUIData.java)

`MainUIData` 122 · `instance` 130 · `isCardMultilineTitleEnabled` 138 · `setCardMultilineTitleEnabled` 142 · `isCardMultilineSubtitleEnabled` 147 · `setCardMultilineSubtitleEnabled` 151 · `isCardTextAutoScrollEnabled` 156 · `setCardTextAutoScrollEnabled` 160 · `getCardTitleLinesNum` 165 · `setCartTitleLinesNum` 169 · `getThumbQuality` 174 · `setThumbQuality` 178 · `getVideoGridScale` 183 · `setVideoGridScale` 188 · `getUIScale` 194 · `setUIScale` 198 · `getColorSchemes` 204 · `getColorScheme` 208 · `setColorScheme` 212 · `getChannelCategorySorting` 217 · `setChannelCategorySorting` 221 · `getPlaylistsStyle` 226 · `setPlaylistsStyle` 230 · `isUploadsOldLookEnabled` 235 · `setUploadsOldLookEnabled` 239 · `isChannelsFilterEnabled` 244 · `setChannelsFilterEnabled` 248 · `isPinnedChannelRowsEnabled` 253 · `setPinnedChannelRowsEnabled` 257 · `isChannelSearchBarEnabled` 262 · `setChannelSearchBarEnabled` 266 · `isUploadsAutoLoadEnabled` 271 · `setUploadsAutoLoadEnabled` 275 · `getCardTextScrollSpeed` 280 · `setCardTextScrollSpeed` 284 · `isMenuItemEnabled` 292 · `setMenuItemEnabled` 296 · `setMenuItemDisabled` 301 · `getMenuItemsOrdered` 306 · `getMenuItemIndex` 310 · `setMenuItemIndex` 314 · `isTopButtonEnabled` 329 · `setTopButtonEnabled` 333 · `setTopButtonDisabled` 338 · `getCardPreviewType` 343 · `setCardPreviewType` 347 · `isUnlocalizedTitlesEnabled` 352 · `setUnlocalizedTitlesEnabled` 356 · `isUiTweakEnabled` 361 · `setUiTweakEnabled` 365 · `setUiTweakDisabled` 370 · `initColorSchemes` 375 · `restoreState` 426 · `persistNow` 486 · `persistState` 490 · `persistStateInt` 495 · `ColorScheme` 511 · `updateDefaultValues` 523 · `onProfileChanged` 540

### [NetworkData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/NetworkData.java)

`NetworkData` 11 · `instance` 15 · `isConscryptEnabled` 23 · `setConscryptEnabled` 29

### [PlayerData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/PlayerData.java)

`SpeedItem` 109 · `fromString` 114 · `toString` 126 · `PlayerData` 131 · `instance` 139 · `getOKButtonBehavior` 147 · `setOKButtonBehavior` 151 · `getUiHideTimeoutSec` 156 · `setUiHideTimeoutSec` 160 · `getSeekPreviewMode` 165 · `setSeekPreviewMode` 169 · `isSeekConfirmPauseEnabled` 174 · `setSeekConfirmPauseEnabled` 178 · `isSeekConfirmPlayEnabled` 183 · `setSeekConfirmPlayEnabled` 187 · `isClockEnabled` 192 · `setClockEnabled` 196 · `isGlobalClockEnabled` 201 · `setGlobalClockEnabled` 205 · `isGlobalEndingTimeEnabled` 210 · `setGlobalEndingTimeEnabled` 214 · `isRemainingTimeEnabled` 219 · `setRemainingTimeEnabled` 223 · `isEndingTimeEnabled` 228 · `setEndingTimeEnabled` 232 · `isQualityInfoEnabled` 237 · `setQualityInfoEnabled` 241 · `setBackgroundMode` 246 · `getBackgroundMode` 251 · `setPlaybackMode` 255 · `getPlaybackMode` 260 · `isAllSpeedEnabled` 264 · `setAllSpeedEnabled` 268 · `isSpeedPerVideoEnabled` 275 · `setSpeedPerVideoEnabled` 279 · `isLegacyCodecsForced` 286 · `setLegacyCodecsForced` 290 · `isAfrEnabled` 295 · `setAfrEnabled` 299 · `isAfrFpsCorrectionEnabled` 304 · `setAfrFpsCorrectionEnabled` 308 · `isAfrResSwitchEnabled` 313 · `setAfrResSwitchEnabled` 317 · `getAfrPauseMs` 322 · `setAfrPauseMs` 326 · `isDoubleRefreshRateEnabled` 331 · `setDoubleRefreshRateEnabled` 335 · `isTooltipsEnabled` 340 · `setTooltipsEnabled` 344 · `isNumberKeySeekEnabled` 349 · `setNumberKeySeekEnabled` 353 · `getFormat` 358 · `setFormat` 381 · `setTempVideoFormat` 403 · `getTempVideoFormat` 407 · `getLastSubtitleFormat` 411 · `getLastSubtitleFormats` 415 · `setLastSubtitleFormat` 419 · `enableSubtitlesPerChannel` 429 · `disableSubtitlesPerChannel` 434 · `isSubtitlesPerChannelEnabled` 439 · `isSubtitlesPerChannelEnabled` 447 · `setSubtitlesPerChannelEnabled` 451 · `setVideoBufferType` 456 · `getVideoBufferType` 461 · `getSubtitleStyles` 465 · `getSubtitleStyle` 469 · `setSubtitleStyle` 473 · `getSubtitleScale` 478 · `setSubtitleScale` 482 · `getSubtitlePosition` 487 · `setSubtitlePosition` 491 · `getPlayerVolume` 496 · `setPlayerVolume` 500 · `getResizeMode` 505 · `setResizeMode` 509 · `getZoomPercents` 514 · `setZoomPercents` 518 · `getAspectRatio` 523 · `setAspectRatio` 527 · `getRotationAngle` 532 · `setRotationAngle` 536 · `isVideoFlipEnabled` 541 · `setVideoFlipEnabled` 545 · `getSpeed` 550 · `setSpeed` 554 · `getSpeed` 558 · `setSpeed` 573 · `getLastSpeed` 590 · `setLastSpeed` 594 · `isSpeedPerChannelEnabled` 602 · `setSpeedPerChannelEnabled` 606 · `isAudioDelayEnabled` 613 · `setAudioDelayEnabled` 617 · `getAudioDelayMs` 622 · `setAudioDelayMs` 626 · `getPitch` 631 · `setPitch` 635 · `getAudioLanguage` 640 · `setAudioLanguage` 644 · `getLastAudioLanguages` 650 · `setLastAudioLanguage` 654 · `getSubtitleLanguage` 659 · `setSubtitleLanguage` 663 · `getSleepTimerHours` 668 · `setSleepTimerHours` 672 · `isTimeCorrectionEnabled` 677 · `setTimeCorrectionEnabled` 681 · `isSkip24RateEnabled` 686 · `setSkip24RateEnabled` 690 · `isSkipShortsEnabled` 695 · `setSkipShortsEnabled` 699 · `isLiveChatEnabled` 704 · `setLiveChatEnabled` 708 · `getDefaultAudioFormat` 713 · `getDefaultVideoFormat` 720 · `getDefaultSubtitleFormat` 738 · `getSeekIncrementMs` 742 · `setSeekIncrementMs` 746 · `setAfrSwitchTimeMs` 751 · `getAfrSwitchTimeMs` 755 · `initSubtitleStyles` 759 · `initDefaultFormats` 775 · `restoreState` 782 · `persistNow` 867 · `persistState` 871 · `persistStateInt` 876 · `onProfileChanged` 892

### [PlayerTweaksData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/PlayerTweaksData.java)

`PlayerTweaksData` 117 · `instance` 123 · `isAmlogicFixEnabled` 131 · `setAmlogicFixEnabled` 135 · `isAmazonFrameDropFixEnabled` 140 · `setAmazonFrameDropFixEnabled` 144 · `isSonyFrameDropFixEnabled` 149 · `setSonyFrameDropFixEnabled` 153 · `isSnappingToVsyncDisabled` 158 · `setSnappingToVsyncDisabled` 162 · `isProfileLevelCheckSkipped` 167 · `setProfileLevelCheckSkipped` 171 · `isSWDecoderForced` 176 · `setSWDecoderForced` 180 · `isTextureViewEnabled` 185 · `setTextureViewEnabled` 189 · `isSetOutputSurfaceWorkaroundEnabled` 194 · `setSetOutputSurfaceWorkaroundEnabled` 202 · `isAudioSyncFixEnabled` 207 · `setAudioSyncFixEnabled` 211 · `isKeepFinishedActivityEnabled` 219 · `setKeepFinishedActivityEnabled` 226 · `isHlsStreamsForced` 231 · `setHlsStreamsForced` 235 · `isDashUrlStreamsForced` 241 · `setDashUrlStreamsForced` 245 · `isPlaybackNotificationsDisabled` 251 · `setPlaybackNotificationsDisabled` 255 · `isTunneledPlaybackEnabled` 260 · `setTunneledPlaybackEnabled` 264 · `isUnsafeAudioFormatsEnabled` 269 · `setUnsafeAudioFormatsEnabled` 273 · `isPlayerButtonEnabled` 278 · `setPlayerButtonEnabled` 282 · `setPlayerButtonDisabled` 287 · `getPlayerDataSource` 292 · `setPlayerDataSource` 296 · `isAltPresetsEnabled` 301 · `setAltPresetsEnabled` 305 · `isAvcOverVp9Preferred` 310 · `setAvcOverVp9Preferred` 314 · `isRememberPositionOfShortVideosEnabled` 319 · `setRememberPositionOfShortVideosEnabled` 323 · `isRememberPositionOfLiveVideosEnabled` 328 · `setRememberPositionOfLiveVideosEnabled` 332 · `isSuggestionsDisabled` 337 · `setSuggestionsDisabled` 341 · `isChatPlacedLeft` 346 · `setChatPlacedLeft` 350 · `isCommentsPlacedLeft` 355 · `setCommentsPlacedLeft` 359 · `isRealChannelIconEnabled` 364 · `setRealChannelIconEnabled` 368 · `getPixelRatio` 373 · `setPixelRatio` 377 · `isQualityInfoBitrateEnabled` 382 · `setQualityInfoBitrateEnabled` 386 · `isAudioTimeStretchingEnabled` 391 · `setAudioTimeStretchingEnabled` 395 · `isSpeedButtonOldBehaviorEnabled` 400 · `setSpeedButtonOldBehaviorEnabled` 404 · `isOculusQuestFixEnabled` 409 · `setOculusQuestFixEnabled` 413 · `isButtonLongClickEnabled` 418 · `setButtonLongClickEnabled` 422 · `isLongSpeedListEnabled` 427 · `setLongSpeedListEnabled` 431 · `isExtraLongSpeedListEnabled` 437 · `setExtraLongSpeedListEnabled` 441 · `isAllFormatsUnlocked` 447 · `setAllFormatsUnlocked` 451 · `isBufferOnStreamsDisabled` 456 · `setBufferOnStreamsDisabled` 460 · `isSectionPlaylistEnabled` 465 · `setSectionPlaylistEnabled` 469 · `isScreenOffTimeoutEnabled` 474 · `setScreenOffTimeoutEnabled` 478 · `getScreenOffTimeoutSec` 483 · `setScreenOffTimeoutSec` 487 · `getScreenOffDimmingPercents` 493 · `setScreenOffDimmingPercents` 497 · `isBootScreenOffEnabled` 502 · `setBootScreenOffEnabled` 506 · `isUIAnimationsEnabled` 511 · `setUIAnimationsEnabled` 515 · `isLikesCounterEnabled` 520 · `setLikesCounterEnabled` 524 · `isChapterNotificationEnabled` 529 · `setChapterNotificationEnabled` 533 · `isPlayerUiOnNextEnabled` 538 · `setPlayerUiOnNextEnabled` 542 · `isPlayerAutoVolumeEnabled` 547 · `setPlayerAutoVolumeEnabled` 551 · `isAudioFocusEnabled` 556 · `setAudioFocusEnabled` 560 · `isSyncRowButtonIndexEnabled` 565 · `setSyncRowButtonIndexEnabled` 569 · `isLoopShortsEnabled` 574 · `setLoopShortsEnabled` 578 · `isQuickSkipShortsEnabled` 583 · `setQuickSkipShortsEnabled` 587 · `isQuickSkipShortsAltEnabled` 593 · `setQuickSkipShortsAltEnabled` 597 · `resetSkipShortsSettings` 603 · `isQuickSkipVideosEnabled` 608 · `setQuickSkipVideosEnabled` 612 · `isQuickSkipVideosAltEnabled` 618 · `setQuickSkipVideosAltEnabled` 622 · `isQuickSkipChaptersEnabled` 628 · `setQuickSkipChaptersEnabled` 632 · `resetQuickSkipVideosSettings` 638 · `resetDpadLeftRightSettings` 644 · `resetDpadUpDownSettings` 650 · `isHighBitrateFormatsEnabled` 657 · `setHighBitrateFormatsEnabled` 661 · `getPreferredDnsType` 665 · `setPreferredDnsType` 669 · `isNetworkErrorFixingDisabled` 673 · `setNetworkErrorFixingDisabled` 677 · `isDontResizeVideoToFitDialogEnabled` 682 · `setDontResizeVideoToFitDialogEnabled` 686 · `isSuggestionsHorizontallyScrolled` 691 · `setSuggestionsHorizontallyScrolled` 695 · `isQueueRespectsPlaybackMode` 700 · `setQueueRespectsPlaybackMode` 704 · `isLiveEdgeEnabled` 709 · `setLiveEdgeEnabled` 713 · `restoreData` 718 · `persistNow` 797 · `persistData` 801 · `persistDataInt` 805 · `updateDefaultValues` 825 · `onProfileChanged` 834

### [RemoteControlData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/RemoteControlData.java)

`RemoteControlData` 27 · `instance` 33 · `enableDeviceLink` 41 · `isDeviceLinkEnabled` 46 · `enableFinishOnDisconnect` 51 · `isFinishOnDisconnectEnabled` 56 · `enableConnectMessages` 60 · `isConnectMessagesEnabled` 65 · `disableRemoteHistory` 69 · `isRemoteHistoryDisabled` 74 · `getLastVideo` 78 · `setLastVideo` 82 · `enableDial` 87 · `isDialEnabled` 92 · `isRemoteListeningEnabled` 99 · `getDialUdn` 106 · `setConnectedBefore` 114 · `isConnectedBefore` 119 · `restoreState` 123 · `persistState` 140

### [SearchData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/SearchData.java)

`SearchData` 28 · `instance` 33 · `isInstantVoiceSearchEnabled` 41 · `setInstantVoiceSearchEnabled` 45 · `isFocusOnResultsEnabled` 50 · `setFocusOnResultsEnabled` 54 · `getSearchOptions` 59 · `setSearchOptions` 63 · `isKeyboardAutoShowEnabled` 68 · `setKeyboardAutoShowEnabled` 72 · `isKeyboardFixEnabled` 77 · `setKeyboardFixEnabled` 81 · `isTypingCorrectionDisabled` 86 · `setTypingCorrectionDisabled` 90 · `setTrendingSearchesEnabled` 95 · `isTrendingSearchesEnabled` 100 · `isTempBackgroundModeEnabled` 104 · `setTempBackgroundModeEnabled` 108 · `getTempBackgroundModeClass` 113 · `setTempBackgroundModeClass` 117 · `getSpeechRecognizerType` 121 · `setSpeechRecognizerType` 125 · `isSearchHistoryDisabled` 130 · `setSearchHistoryDisabled` 134 · `isPopularSearchesDisabled` 139 · `setPopularSearchesDisabled` 143 · `restoreData` 148 · `persistData` 170

### [SponsorBlockData](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/prefs/SponsorBlockData.java)

`SponsorBlockData` 41 · `instance` 49 · `initLocalizedMapping` 57 · `initColorMapping` 70 · `initAllCategories` 83 · `getLocalizedRes` 96 · `getColorRes` 100 · `getAllCategories` 104 · `getEnabledCategories` 108 · `enableColorMarker` 122 · `disableColorMarker` 127 · `isColorMarkerEnabled` 132 · `isColorMarkersEnabled` 136 · `excludeChannel` 140 · `stopExcludingChannel` 145 · `isChannelExcluded` 150 · `toggleExcludeChannel` 154 · `getActions` 166 · `getAction` 170 · `setAction` 180 · `isSponsorBlockEnabled` 191 · `setSponsorBlockEnabled` 195 · `isActionsEnabled` 200 · `isDontSkipSegmentAgainEnabled` 210 · `setDontSkipSegmentAgainEnabled` 214 · `isPaidContentNotificationEnabled` 219 · `setPaidContentNotificationEnabled` 223 · `getIgnoredDurationMs` 228 · `setIgnoredDurationMs` 232 · `isAltServerEnabled` 237 · `enableAltServer` 241 · `restoreState` 245 · `persistState` 307

### [SidebarService](../../common/src/main/java/com/liskovsoft/smartyoutubetv2/common/app/presenters/service/SidebarService.java)

`SidebarService` 31 · `instance` 39 · `getPinnedItems` 47 · `addPinnedItem` 51 · `removePinnedItem` 68 · `enableSection` 73 · `getDefaultSections` 109 · `getDefaultSectionIndex` 113 · `isSectionPinned` 131 · `getSectionIndex` 136 · `renameSection` 145 · `moveSectionUp` 154 · `moveSectionDown` 158 · `canMoveSectionUp` 162 · `canMoveSectionDown` 166 · `canShiftSection` 170 · `shiftSection` 180 · `findPinnedItemIndex` 196 · `setBootSectionId` 210 · `getBootSectionId` 216 · `enableSettingsSection` 220 · `isSettingsSectionEnabled` 226 · `getSectionId` 230 · `initSections` 238 · `initPinnedItems` 259 · `cleanupPinnedItems` 271 · `restoreState` 290 · `transferOldPinnedItems` 311 · `persistState` 323 · `onProfileChanged` 328

### [CaptionAudit](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionAudit.java)

`use` 20 · `prune` 25 · `redact` 36 · `write` 41

### [CaptionBatch](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionBatch.java)

`width` 23 · `limits` 27 · `decode` 37 · `error` 90

### [CaptionCache](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionCache.java)

`CaptionCache` 31 · `hex` 38 · `open` 45 · `add` 83 · `prune` 93 · `width` 108 · `read` 110 · `readFile` 126 · `append` 189

### [CaptionCue](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionCue.java)

`CaptionCue` 8

### [CaptionRefiner](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionRefiner.java)

`now` 35 · `sameConfig` 68 · `save` 74 · `group` 81 · `restore` 91 · `context` 104 · `step` 110 · `accept` 155 · `permanent` 166 · `logFailure` 173 · `throttle` 181 · `throttled` 188 · `focus` 190 · `leave` 219 · `leave` 221 · `reset` 232 · `size` 239 · `pump` 241

### [CaptionStyle](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionStyle.java)

`loadFonts` 29 · `load` 47 · `prefs` 51 · `load` 55 · `range` 68 · `save` 73 · `apply` 80 · `format` 106 · `fitLine` 125 · `liftForControls` 140

### [CaptionText](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionText.java)

`speech` 18 · `display` 25 · `prepare` 31 · `canJoin` 42

### [CaptionTranslator](../../smarttubetv/src/main/java/dev/luma/youtubetv/CaptionTranslator.java)

`Frame` 21 · `resumeReview` 39 · `leaveReview` 46 · `persistentNotice` 51 · `takeCompletion` 57 · `CaptionTranslator` 64 · `setTrack` 72 · `update` 101 · `schedule` 157 · `clear` 211 · `now` 223 · `firstStartingAfter` 264 · `store` 274 · `failed` 281 · `status` 314

### [ChineseDisplay](../../smarttubetv/src/main/java/dev/luma/youtubetv/ChineseDisplay.java)

`ChineseDisplay` 15 · `title` 17 · `metadata` 23 · `simplify` 34 · `apply` 44

### [EnglishCaptions](../../smarttubetv/src/main/java/dev/luma/youtubetv/EnglishCaptions.java)

`tracks` 40 · `load` 46 · `loadTracks` 48 · `empty` 83 · `english` 87 · `captionUrl` 93 · `parse` 128 · `parseJson` 156 · `parseXml` 185 · `ttmlTime` 227 · `time` 239 · `parseVtt` 249 · `vttTime` 287 · `add` 294

### [ModelDirectory](../../smarttubetv/src/main/java/dev/luma/youtubetv/ModelDirectory.java)

`fetch` 40 · `gemini` 67 · `dashScope` 92 · `allowsText` 121 · `contains` 125 · `compatible` 131 · `add` 144 · `sorted` 150 · `get` 160 · `checkCanceled` 197 · `cancel` 201

### [NativeCaptions](../../smarttubetv/src/main/java/dev/luma/youtubetv/NativeCaptions.java)

`NativeCaptions` 61 · `NativeCaptions` 65 · `hasAiCaptions` 87 · `isAiCaptionsEnabled` 91 · `toggleAiCaptions` 95 · `setAiCaptionsEnabled` 102 · `select` 110 · `bind` 117 · `resume` 124 · `stop` 129 · `resetVideoState` 141 · `deactivate` 154 · `applyVisibilityState` 169 · `notifyStateChanged` 183 · `reload` 187 · `notice` 279 · `hideBanner` 292 · `asTracks` 300 · `fetch` 314 · `render` 334 · `setText` 370

### [SettingsActivity](../../smarttubetv/src/main/java/dev/luma/youtubetv/SettingsActivity.java)

`current` 78 · `buildPage` 146 · `actionListener` 241 · `switchTab` 253 · `paintTabs` 285 · `choices` 294 · `index` 307 · `step` 322 · `choose` 329 · `render` 348 · `explain` 364 · `open` 407 · `editKey` 419 · `editKey` 423 · `fetchModels` 441 · `complete` 479 · `cancelRequest` 487 · `save` 495

### [SpeechCues](../../smarttubetv/src/main/java/dev/luma/youtubetv/SpeechCues.java)

`prepare` 29 · `clean` 81 · `flush` 89

### [StudioDialogs](../../smarttubetv/src/main/java/dev/luma/youtubetv/StudioDialogs.java)

`add` 76 · `actions` 82 · `show` 102 · `ask` 123 · `key` 128 · `waitFor` 205 · `choose` 218 · `picker` 222 · `close` 320

### [StudioPreview](../../smarttubetv/src/main/java/dev/luma/youtubetv/StudioPreview.java)

`update` 77 · `isFull` 93 · `fullScreen` 95 · `explain` 110

### [StudioUi](../../smarttubetv/src/main/java/dev/luma/youtubetv/StudioUi.java)

`dp` 34 · `previewScale` 35 · `canvas` 37 · `place` 57 · `text` 64 · `line` 74 · `strip` 81 · `tile` 87 · `button` 95 · `animate` 110 · `captionMark` 116 · `set` 193 · `highlight` 200

### [TranslationAccount](../../smarttubetv/src/main/java/dev/luma/youtubetv/TranslationAccount.java)

`TranslationAccount` 17 · `current` 19 · `fallbackKey` 34 · `sha256Hex` 48

### [TranslationService](../../smarttubetv/src/main/java/dev/luma/youtubetv/TranslationService.java)

`translate` 31 · `translateBatch` 35 · `translate` 41 · `payload` 109 · `readResponse` 168 · `content` 180 · `decodeBatch` 201 · `decodeBatch` 205 · `ensureOpen` 228 · `message` 267

### [TranslationSettings](../../smarttubetv/src/main/java/dev/luma/youtubetv/TranslationSettings.java)

`fromLegacy` 41 · `TranslationSettings` 65 · `defaults` 76 · `Identity` 85 · `guest` 99 · `signed` 103 · `signed` 107 · `active` 137 · `get` 139 · `put` 145 · `restore` 150 · `serialize` 167 · `save` 187 · `importGuest` 200 · `accountId` 222 · `requireAccount` 226 · `requireCurrent` 235 · `profile` 237 · `load` 250 · `isConfigured` 254 · `validateKey` 264 · `validateModel` 273 · `validModel` 277 · `authorize` 284 · `completionUrl` 296 · `clean` 319

### [ReleaseInfo](../../common/src/main/java/dev/luma/verba/updates/ReleaseInfo.java)

`ReleaseInfo` 27 · `parse` 43 · `latest` 51 · `trusted` 67 · `open` 77 · `download` 105 · `copy` 114

### [UpdateActivity](../../common/src/main/java/dev/luma/verba/updates/UpdateActivity.java)

`refresh` 77 · `offer` 92 · `begin` 103 · `fetch` 127 · `verify` 155 · `code` 167 · `signers` 171 · `install` 175 · `alive` 189 · `panel` 197 · `dp` 210 · `label` 211 · `tile` 218 · `button` 224

### [VerbaUpdates](../../common/src/main/java/dev/luma/verba/updates/VerbaUpdates.java)

`VerbaUpdates` 25 · `prefs` 27 · `enabled` 31 · `enable` 35 · `arm64` 39 · `installedCode` 43 · `show` 48 · `onBrowse` 55 · `available` 67 · `check` 71

## Android 视觉资源

基线中的布局 XML、状态选色、默认尺寸、专属图形和字体均在下面列出。Android 的色码为 AARRGGBB 或 RRGGBB。解析时同时展开样式继承、状态、设备和语言覆盖。只给字体和图片做二进制拷贝，矢量路径按原 viewport 绘制。

| 文件 | SHA-256 |
|---|---|
| [color/verba_action_text.xml](../../smarttubetv/src/main/res/color/verba_action_text.xml) | `fff02104979edb80893d6596fd8430a1b8b74829b081be43fbe0344b2e1fbf4f` |
| [drawable/verba_action.xml](../../smarttubetv/src/main/res/drawable/verba_action.xml) | `da368b39771f2c0738aaa6ec35cf32806d285480da29d739395ed64d5518befe` |
| [drawable/verba_banner.xml](../../smarttubetv/src/main/res/drawable/verba_banner.xml) | `580f93b54cb8f316dd5c8b2967907d6194f7f3be06d5caca0245396eb134cd1f` |
| [drawable/verba_button.xml](../../smarttubetv/src/main/res/drawable/verba_button.xml) | `8563e78ac30b0bbe24717eff424cf182ddf4170ee9f6818ee1bb4070878e7978` |
| [drawable/verba_caption_bg.xml](../../smarttubetv/src/main/res/drawable/verba_caption_bg.xml) | `817eeb9ff3fcdfa53af70fdf9d98aa6c382352a41d4ed68e2c0a1df3cd7e489b` |
| [drawable/verba_cc_spark.xml](../../smarttubetv/src/main/res/drawable/verba_cc_spark.xml) | `ef777aa1156df2182bea20ff80884a62053ff732e1e4914acfbb16e9c3aa23a7` |
| [drawable/verba_guest_shade.xml](../../smarttubetv/src/main/res/drawable/verba_guest_shade.xml) | `e8159ef23abf3c84bce88e41c194bd91c0baab42e162fed3e552377fa3799bd6` |
| [drawable/verba_header.xml](../../smarttubetv/src/main/res/drawable/verba_header.xml) | `f3526a0bfb856e9b42f751af45611839165a97abd4bfa81b96f630ebc220de75` |
| [drawable/verba_icon.xml](../../smarttubetv/src/main/res/drawable/verba_icon.xml) | `78a64e21f63794b163628d4ba61d1de323518018c235e7aba68d0222c92d976e` |
| [drawable/verba_notice_surface.xml](../../smarttubetv/src/main/res/drawable/verba_notice_surface.xml) | `d680805c21dbc911d0dec79bee8b2b0a5c135119a4b419f6e8789931bbe789e4` |
| [drawable/verba_preference.xml](../../smarttubetv/src/main/res/drawable/verba_preference.xml) | `37d0d3c061af46c777197ef397749d79c5c99b8ec40d9ffb2ea59ac63b545801` |
| [drawable/verba_qr_paper.xml](../../smarttubetv/src/main/res/drawable/verba_qr_paper.xml) | `79f85c62f7949f7056e5a1a99a4c5e2346bf84eefac5058b7bab68be59c5672d` |
| [drawable/verba_search_light.xml](../../smarttubetv/src/main/res/drawable/verba_search_light.xml) | `e58952835c24c80ab3274fc06e06aea8202082b4756133541c9c9d89b0615b67` |
| [drawable/verba_search_wave.xml](../../smarttubetv/src/main/res/drawable/verba_search_wave.xml) | `1b65201e223a38ef8d62ac84b530e19cf8dc8c77de6203e05bfde615a0a53319` |
| [drawable/verba_setting_tile.xml](../../smarttubetv/src/main/res/drawable/verba_setting_tile.xml) | `9d54493606ba492cb41349fe64bc2e2565a5c0a65f7c81f41493a10a0aa0ed16` |
| [drawable/verba_shade.xml](../../smarttubetv/src/main/res/drawable/verba_shade.xml) | `3564ef57bfa6527bbbc043eec6ce43c2cc8c2586db95a65517fd8c4d330e95e2` |
| [drawable/verba_spark.xml](../../smarttubetv/src/main/res/drawable/verba_spark.xml) | `ed6c0f0939794efd7844a35d3748a329c7b193ae19874a42726abf1953f859c0` |
| [drawable/verba_video_focus.xml](../../smarttubetv/src/main/res/drawable/verba_video_focus.xml) | `51b7eccddada14e44de79901a761dce1f90b2f8056db61675acf242f1dff2a04` |
| [drawable/verba_video_tile.xml](../../smarttubetv/src/main/res/drawable/verba_video_tile.xml) | `a4c800543f9475c04715b063c6fb32b3e3781aa7ed95a0db17ea2acde8484bdd` |
| [drawable-nodpi/verba_preview.png](../../smarttubetv/src/main/res/drawable-nodpi/verba_preview.png) | `f096150983a3cfcd162ef4b7d5b9824ee012646c1276d2f00b3a69d0b1893fe7` |
| [font/jakarta_medium.ttf](../../smarttubetv/src/main/res/font/jakarta_medium.ttf) | `8915a132f2240209c9b5a8e8dee037f317d529036069ea75e2af40a50a418797` |
| [font/noto_sc_semibold.ttf](../../smarttubetv/src/main/res/font/noto_sc_semibold.ttf) | `7dcc535199688ac3236bde00de3c3987c4942c4c0ea955de2d71a191da1d046d` |
| [layout/abc_tooltip.xml](../../smarttubetv/src/main/res/layout/abc_tooltip.xml) | `5efd5bba7d5d4f111f797ca2261d11ffdd1547c58c370f858f51058f8369ae4b` |
| [layout/activity_playback.xml](../../smarttubetv/src/main/res/layout/activity_playback.xml) | `6ef73d8de374071624de01d81d49e6993922fc5797f08a5df9c33da464230a3b` |
| [layout/channel_card.xml](../../smarttubetv/src/main/res/layout/channel_card.xml) | `d131e508285f03e2c1996befb6da8cd7ac1a78d3506d6b0be431224441688389` |
| [layout/channel_header.xml](../../smarttubetv/src/main/res/layout/channel_header.xml) | `23f13ffa5758a0d770c6c600721812a02cffeaeb3ce6dd8638ff14fa98274e90` |
| [layout/chat_preference_fragment.xml](../../smarttubetv/src/main/res/layout/chat_preference_fragment.xml) | `a8ff1af29fb2d86305c7493c339d73075d25047a8e216bd7dd002a5cd55c2893` |
| [layout/dialog_list_preference_item_multi.xml](../../smarttubetv/src/main/res/layout/dialog_list_preference_item_multi.xml) | `5214f308f41bebdeb5f03c73d33ddec9bca4ac1750c7f078596f452860a10143` |
| [layout/fragment_app_settings.xml](../../smarttubetv/src/main/res/layout/fragment_app_settings.xml) | `d692dc98b5bc07e69eaacd258f0bdba0c0fc905bd1b4cb3ff04330304a539980` |
| [layout/fragment_channel.xml](../../smarttubetv/src/main/res/layout/fragment_channel.xml) | `3144904f1e9f238108cca5301d5c05aa5bcfe4e8c5b2d4c0acd536fe37d751ea` |
| [layout/fragment_channel_uploads.xml](../../smarttubetv/src/main/res/layout/fragment_channel_uploads.xml) | `6a9afa744f54c69761a6652d4261921acae3ddc1de3f9fedf66a6581794b2fc4` |
| [layout/fragment_grid.xml](../../smarttubetv/src/main/res/layout/fragment_grid.xml) | `1a9018397c2a429dc2962a2b2832127c8995fee544954032153a0a521c0dd8f6` |
| [layout/fragment_main.xml](../../smarttubetv/src/main/res/layout/fragment_main.xml) | `c0efb4bec6ed6e4a2bcde5dfe38fafb8da1051b1d14dd84caebe458c14d2c415` |
| [layout/fragment_multi_grid.xml](../../smarttubetv/src/main/res/layout/fragment_multi_grid.xml) | `b15044e0c4a5c071201008668584d880db925c707795def0f5c55dce9d80e0b5` |
| [layout/fragment_playback.xml](../../smarttubetv/src/main/res/layout/fragment_playback.xml) | `ca454b441374a967e498b83f05a41cf97b03b122461f1be3dcba9ded713b773d` |
| [layout/fragment_search_tags.xml](../../smarttubetv/src/main/res/layout/fragment_search_tags.xml) | `f7b9d20b2648f2f9cb93715d2854af776ab2bb21ea05994fcbdd55cff2d94b79` |
| [layout/fragment_signin.xml](../../smarttubetv/src/main/res/layout/fragment_signin.xml) | `7cccbfaa0c6ab1352cbdea8186802d783b4a31cf8d8e9f9084fa0269888f7743` |
| [layout/fragment_webbrowser.xml](../../smarttubetv/src/main/res/layout/fragment_webbrowser.xml) | `f23589b4d2f6490fad91381e4fbbe26b816a3b8da737182c095ee28dd16f965a` |
| [layout/guidedstep_second_guidance.xml](../../smarttubetv/src/main/res/layout/guidedstep_second_guidance.xml) | `8b1c8e1791e8f1f0a3306299800f3591efa9f7674bb6d0b82f7b72d995b99439` |
| [layout/icon_header_item.xml](../../smarttubetv/src/main/res/layout/icon_header_item.xml) | `c900e3658911f1bea3906df6f04c9089ef9ddc241abdbed741703905ab86aa99` |
| [layout/lb_browse_title.xml](../../smarttubetv/src/main/res/layout/lb_browse_title.xml) | `f5dd54f9809c5cd3b11a57af4b83534a7bc41bd86d94ee5cf80d3ddc98010a79` |
| [layout/lb_control_bar.xml](../../smarttubetv/src/main/res/layout/lb_control_bar.xml) | `c184a78b145eb03816a5a1b70072c415b6f28c89dfb9a54403265e4a32e0b47f` |
| [layout/lb_control_button_primary.xml](../../smarttubetv/src/main/res/layout/lb_control_button_primary.xml) | `8ee73ffccba365e62c69b2f287a3420d1af5783bb4792a9a9bad3356c6e3af24` |
| [layout/lb_control_button_secondary.xml](../../smarttubetv/src/main/res/layout/lb_control_button_secondary.xml) | `ebb6fe5d74b0a7f1ef3e87b744b65a97eac3aa32153aa0be9c377e88ed305c32` |
| [layout/lb_image_card_view.xml](../../smarttubetv/src/main/res/layout/lb_image_card_view.xml) | `9a7187448ea916d0080f57bbe423fb0986e3c037769c0f0a1af494eb102dc9d5` |
| [layout/lb_image_card_view_themed_content.xml](../../smarttubetv/src/main/res/layout/lb_image_card_view_themed_content.xml) | `4186659964de38add431f62776a0262a51c393ed74cb59e5932e7887d5a63528` |
| [layout/lb_image_card_view_themed_title.xml](../../smarttubetv/src/main/res/layout/lb_image_card_view_themed_title.xml) | `ef2b1cde6af78c4b39d94c8a7857ce392dcd956968c9a0df7b7224e1dc87e7a6` |
| [layout/lb_playback_fragment.xml](../../smarttubetv/src/main/res/layout/lb_playback_fragment.xml) | `61a66a3d0b163dac3b236da6490d4b138dd97d7c8a8260c4792f3c12dc6e335f` |
| [layout/lb_playback_transport_controls_row.xml](../../smarttubetv/src/main/res/layout/lb_playback_transport_controls_row.xml) | `8a0046f29f18b608e02a0982fe526eb0c93fe98a0fa9418ec85c8305f9075204` |
| [layout/lb_search_bar.xml](../../smarttubetv/src/main/res/layout/lb_search_bar.xml) | `d4c72320c0d2d61ce7cef1e3c8bb063da967a8a2ffa260985ab73591c1ce7d10` |
| [layout/lb_title_view.xml](../../smarttubetv/src/main/res/layout/lb_title_view.xml) | `4472db31ff0015e47b576a4f8a3e94d0444e424b9a672ceb8c1f3d397b19216e` |
| [layout/lb_title_view_logo.xml](../../smarttubetv/src/main/res/layout/lb_title_view_logo.xml) | `bad49f445fb559a20c22629d8238986c0c353c3835a1fea36f083a5d84830cd3` |
| [layout/lb_vertical_grid.xml](../../smarttubetv/src/main/res/layout/lb_vertical_grid.xml) | `ad203532d5a26044b97e366515ae35797b13f6011fd720dc37f22fac222fda09` |
| [layout/lb_vertical_grid1.xml](../../smarttubetv/src/main/res/layout/lb_vertical_grid1.xml) | `a2eeb333a179266ac66c99669cfd5bd5da3683acf56f5c732746a74dce04d157` |
| [layout/lb_vertical_grid2.xml](../../smarttubetv/src/main/res/layout/lb_vertical_grid2.xml) | `be4edcb710ab32f926e95ca32f98512c71a236d5cc97e12c838a359f2928a757` |
| [layout/lb_video_card_view.xml](../../smarttubetv/src/main/res/layout/lb_video_card_view.xml) | `0be785dc8145c4fce75b2c84e739140108d39cd05587b95ad613b22ffe624efb` |
| [layout/lb_video_surface.xml](../../smarttubetv/src/main/res/layout/lb_video_surface.xml) | `63c170694c7e3fffe95dfe514a96e116a0d8f7bca73826bb82ec0df859f319e3` |
| [layout/lb_video_texture.xml](../../smarttubetv/src/main/res/layout/lb_video_texture.xml) | `cca0dc844d7a9f8753b3370e3bfef08ab1caff681246ba2f5a2cda2d27414861` |
| [layout/leanback_list_preference_fragment.xml](../../smarttubetv/src/main/res/layout/leanback_list_preference_fragment.xml) | `a63111cc4fda7f2756433c311b724d1723b627fc266ce6ac8ffac5288bd1d698` |
| [layout/leanback_list_preference_item_multi.xml](../../smarttubetv/src/main/res/layout/leanback_list_preference_item_multi.xml) | `1c22b3184984669aa06b64cccaa810eeccf5872c5209b9965e375990878aa85a` |
| [layout/leanback_list_preference_item_single.xml](../../smarttubetv/src/main/res/layout/leanback_list_preference_item_single.xml) | `87a67d086f3c7300e921697a0e49fc8f00782b473c51f2aa97f51f913a653225` |
| [layout/leanback_preference.xml](../../smarttubetv/src/main/res/layout/leanback_preference.xml) | `90a9c47f2bfc4ed8fb80e330a040bbd675dbef929ca17810329c6130c9cf4adc` |
| [layout/leanback_preference_fragment.xml](../../smarttubetv/src/main/res/layout/leanback_preference_fragment.xml) | `db71e32f8bf4bda0b802fa6b7aa61aac3c7ef5a7697f7e94d34069422a1bb1c2` |
| [layout/preference_widget_checkbox.xml](../../smarttubetv/src/main/res/layout/preference_widget_checkbox.xml) | `844cfbdaa07e79614676b480cb225df31ff32cc5d3cf6b91fd487a016f1835b9` |
| [layout/search_field.xml](../../smarttubetv/src/main/res/layout/search_field.xml) | `f484da098c198eec7db276ecf7461c5efbd75e6157a3b5a56f5e99424549219c` |
| [layout/settings_card.xml](../../smarttubetv/src/main/res/layout/settings_card.xml) | `73bd6cac2b645d73bf64ad8e3ef0e1cc83bcb75f0c59b04c8ea1bf1278dd7216` |
| [layout/text_badge_image_view.xml](../../smarttubetv/src/main/res/layout/text_badge_image_view.xml) | `8f6706edf320df028476d51198fdbf8169371bbd206bfd222a00f380adceed7c` |
| [layout/text_badge_image_view_red.xml](../../smarttubetv/src/main/res/layout/text_badge_image_view_red.xml) | `5150649df6bbf8d2c38885e508e599bd69ce19d38c5a7c6fbd8579d130d95080` |
| [layout/verba_guest_home.xml](../../smarttubetv/src/main/res/layout/verba_guest_home.xml) | `050e3ec2c930f8a17ba06ec6a25d1853ea8cb2c3cf25007d5e52d5fbda60b953` |
| [layout/verba_search_guide.xml](../../smarttubetv/src/main/res/layout/verba_search_guide.xml) | `1712b4e302e353c621b9ad88bc333659c8de61e275f519cfa7e4dea6e0057eb4` |
| [layout/view_loading_card.xml](../../smarttubetv/src/main/res/layout/view_loading_card.xml) | `dfd6334cc2121b326fa906cbda10a486701122e40c9744416bec1625ae672422` |
| [layout/view_options_item.xml](../../smarttubetv/src/main/res/layout/view_options_item.xml) | `ad6af0dcf1a841bf58a2b7f7071f25f4da8896302117f5217258c028ebb56ef6` |
| [layout/view_tag_card.xml](../../smarttubetv/src/main/res/layout/view_tag_card.xml) | `02f5ba572d6caf505680c6b496f396f97414c1f561f1e23e6fca63445fe12726` |
| [layout/webbrowser.xml](../../smarttubetv/src/main/res/layout/webbrowser.xml) | `14f1e4a04d18cb6170b9d530e49e3a30edb7caab680adc6a1d6da27e76f4759d` |
| [layout/widget_preview_card.xml](../../smarttubetv/src/main/res/layout/widget_preview_card.xml) | `7b500dbc0389450ab65e7ca1d7756f53afb8c66724d8a7f49b4447901348e177` |
| [layout/youtube_overlay.xml](../../smarttubetv/src/main/res/layout/youtube_overlay.xml) | `a50ef5f4fdd5ce84c288869990aa0b1c544fb86f0fc5d30cf10cddfef1c20ce0` |
| [layout-ldrtl/lb_title_view.xml](../../smarttubetv/src/main/res/layout-ldrtl/lb_title_view.xml) | `6da0220db170056028f29a3dfd5e7e01376fd37632e308f7ab080f453193c35e` |
| [values/colors.xml](../../smarttubetv/src/main/res/values/colors.xml) | `4bc6e005f9a9daca40f501e7f761db748cca0c0807f39162dcad7241719c3b66` |
| [values/dimens.xml](../../smarttubetv/src/main/res/values/dimens.xml) | `788b88888618caaa3101bc54a332550bb87c971d55600b00c20fd8511ec87575` |
| [values/styles.xml](../../smarttubetv/src/main/res/values/styles.xml) | `f57a28a6e4fb6192b1bc0ee66a2627dc08758baac0f17cf4fc561e7ce39ac3bb` |
| [values/verba_browse.xml](../../smarttubetv/src/main/res/values/verba_browse.xml) | `8d6d773ef0ff22c78fd697be2c1331270512a7aeda9db12bab25fa9047c118c7` |
| [values/verba_player.xml](../../smarttubetv/src/main/res/values/verba_player.xml) | `4a279dab19fbeb2b5e734b1679ad2cb089faa40cce8880057ffb50fcbd37e22a` |
