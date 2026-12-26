// KTrade Core — Multi-Language Internationalization (i18n) Engine
// Mirrors LuxAlgo/Vela (`src/locales/`): 8 built-in languages (EN, 简体中文, 繁體中文, 日本語, 한국어, ES, FR, DE)
// with pure-K UTF-8 decoding, CJK-aware visual width estimation, and automatic GPU glyph range collection.

namespace kt_i18n;

import std;

enum Locale {
    En,
    ZhHans,
    ZhHant,
    Ja,
    Ko,
    Es,
    Fr,
    De,
}

const LOCALE_COUNT: i64 = 8;

fn locale_from_index(idx: i64) -> Locale {
    if idx == 1 { return Locale.ZhHans; }
    if idx == 2 { return Locale.ZhHant; }
    if idx == 3 { return Locale.Ja; }
    if idx == 4 { return Locale.Ko; }
    if idx == 5 { return Locale.Es; }
    if idx == 6 { return Locale.Fr; }
    if idx == 7 { return Locale.De; }
    Locale.En
}

fn locale_to_index(loc: Locale) -> i64 {
    match loc {
        En => 0, ZhHans => 1, ZhHant => 2, Ja => 3,
        Ko => 4, Es => 5, Fr => 6, De => 7,
    }
}

fn locale_from_code(code: const u8[:]) -> Locale {
    if code == "zh" || code == "zh-CN" || code == "zh-Hans" || code == "cn" { return Locale.ZhHans; }
    if code == "zh-TW" || code == "zh-Hant" || code == "tw" || code == "hk" { return Locale.ZhHant; }
    if code == "ja" || code == "jp" { return Locale.Ja; }
    if code == "ko" || code == "kr" { return Locale.Ko; }
    if code == "es" { return Locale.Es; }
    if code == "fr" { return Locale.Fr; }
    if code == "de" { return Locale.De; }
    Locale.En
}

fn locale_code(loc: Locale) -> const u8[:] {
    match loc {
        En     => "en",
        ZhHans => "zh-Hans",
        ZhHant => "zh-Hant",
        Ja     => "ja",
        Ko     => "ko",
        Es     => "es",
        Fr     => "fr",
        De     => "de",
    }
}

fn locale_short_label(loc: Locale) -> const u8[:] {
    match loc {
        En     => "EN",
        ZhHans => "中文",
        ZhHant => "繁體",
        Ja     => "日本語",
        Ko     => "한국어",
        Es     => "ES",
        Fr     => "FR",
        De     => "DE",
    }
}

fn locale_native_name(loc: Locale) -> const u8[:] {
    match loc {
        En     => "English",
        ZhHans => "简体中文",
        ZhHant => "繁體中文",
        Ja     => "日本語",
        Ko     => "한국어",
        Es     => "Español",
        Fr     => "Français",
        De     => "Deutsch",
    }
}

// Decode one UTF-8 codepoint starting at `bytes[pos]`; returns (codepoint, byte_len)
fn decode_utf8(bytes: const u8[:], pos: i64) -> u32, i64 {
    if pos >= bytes.len { return 0, 1; }
    let b0 = bytes[pos] as u32;
    if b0 < 0x80 { return b0, 1; }
    if (b0 & 0xE0) == 0xC0 && pos + 1 < bytes.len {
        let b1 = bytes[pos + 1] as u32;
        return ((b0 & 0x1F) << 6) | (b1 & 0x3F), 2;
    }
    if (b0 & 0xF0) == 0xE0 && pos + 2 < bytes.len {
        let b1 = bytes[pos + 1] as u32;
        let b2 = bytes[pos + 2] as u32;
        return ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F), 3;
    }
    if (b0 & 0xF8) == 0xF0 && pos + 3 < bytes.len {
        let b1 = bytes[pos + 1] as u32;
        let b2 = bytes[pos + 2] as u32;
        let b3 = bytes[pos + 3] as u32;
        return ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F), 4;
    }
    return 0x3F, 1;
}

// Visual width estimate in CSS pixels accounting for wide CJK glyphs vs proportional Latin
fn visual_text_width(s: const u8[:], font_size: f32) -> f32 {
    var w: f32 = 0.0;
    var i: i64 = 0;
    while i < s.len {
        let cp, step = decode_utf8(s, i);
        if cp >= 0x1100 {
            w += font_size * 1.02;
        } else if cp == ' ' {
            w += font_size * 0.30;
        } else if cp >= 'A' && cp <= 'Z' {
            w += font_size * 0.64;
        } else {
            w += font_size * 0.54;
        }
        i += step;
    }
    w
}

enum MsgId {
    // Topbar & Chrome
    Indicators,
    Replay,
    DemoBadge,
    LiveBadge,
    UnavailableBadge,
    Volume,
    // Price styles (10)
    StyleCandles,
    StyleHollowCandles,
    StyleBars,
    StyleLine,
    StyleLineMarkers,
    StyleStepLine,
    StyleArea,
    StyleBaseline,
    StyleColumns,
    StyleHeikinAshi,
    // Layout picker & Sync
    ChartLayoutTitle,
    SyncCrosshair,
    SyncSymbol,
    SyncInterval,
    SyncRange,
    // Session menu
    SessionRegular,
    SessionExtended,
    SessionAll,
    // Context menu
    CtxResetView,
    CtxAddAlert,
    CtxToggleLog,
    CtxToggleVpvr,
    CtxToggleHeatmap,
    CtxRemoveDrawings,
    CtxChartSettings,
    // Symbol picker
    SymbolSearchTitle,
    SymbolSearchHint,
    // Indicator picker
    IndicatorPickerTitle,
    IndSearchHint,
    CatAll,
    CatBuiltins,
    CatAverages,
    CatBands,
    CatOscillators,
    CatTrend,
    CatVolatility,
    CatVolume,
    CatOverlays,
    CatPineScript,
    BadgeOverlay,
    BadgePane,
    PineEditorTitle,
    PineRunAdd,
    // Settings dialog
    SettingsTitle,
    TabSymbol,
    TabStatusLine,
    TabScales,
    TabCanvas,
    TabTrading,
    TabTheme,
    CandleColorsHdr,
    Bullish,
    Bearish,
    OptHollowUp,
    OptHeikinAshi,
    OptCandleGlow,
    OptPriceLine,
    OptSessionBg,
    OptVolumeBars,
    OptLegendRows,
    OptCountdown,
    OptWatermark,
    OptLogScale,
    OptPercentScale,
    OptAutoScale,
    OptGridV,
    OptGridH,
    OptDarkCanvas,
    OptVolumeHisto,
    OptVpvrProfile,
    OptDarkTheme,
    LanguageLabel,
    ResetDefaults,
    DoneBtn,
    // Shortcuts modal
    ShortcutsTitle,
    ScOpenSearch,
    ScTrendLine,
    ScHLine,
    ScFib,
    ScUndo,
    ScRedo,
    ScLogScale,
    ScReplay,
    ScClose,
    // Side panel dock
    PanelObjectTree,
    PanelDataWindow,
    PanelWatchlist,
    PanelAlerts,
    MainPaneHdr,
    DrawingsHdr,
    NoDrawings,
    IndicatorsHdr,
    LblOpen,
    LblHigh,
    LblLow,
    LblClose,
    LblChange,
    CreateAlertBtn,
    // Tooltips
    TipSymbolSearch,
    TipChartStyle,
    TipIndicators,
    TipCompare,
    TipReplay,
    TipUndo,
    TipRedo,
    TipHeatmap,
    TipLayout,
    TipScreenshot,
    TipSettings,
    TipTheme,
    TipLanguage,
    TipMagnet,
    TipStayDraw,
    TipLockAll,
    TipHideAll,
    TipClearDrawings,
    TipShortcuts,
    // Bottom bar scale labels
    ScaleAuto,
    ScaleLog,
}

const MSG_COUNT: i64 = 123;

fn tr_en(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "Indicators",
        Replay => "Replay",
        DemoBadge => "DEMO",
        LiveBadge => "LIVE",
        UnavailableBadge => "OFFLINE",
        Volume => "Volume",
        StyleCandles => "Candles",
        StyleHollowCandles => "Hollow Candles",
        StyleBars => "Bars",
        StyleLine => "Line",
        StyleLineMarkers => "Line with Markers",
        StyleStepLine => "Step Line",
        StyleArea => "Area",
        StyleBaseline => "Baseline",
        StyleColumns => "Columns",
        StyleHeikinAshi => "Heikin Ashi",
        ChartLayoutTitle => "CHART LAYOUT (UP TO 4x4)",
        SyncCrosshair => "Crosshair",
        SyncSymbol => "Symbol",
        SyncInterval => "Interval",
        SyncRange => "Range",
        SessionRegular => "Regular (RTH)",
        SessionExtended => "Extended (ETH)",
        SessionAll => "All Sessions",
        CtxResetView => "Reset Chart View",
        CtxAddAlert => "Add Alert at Price",
        CtxToggleLog => "Toggle Log Scale",
        CtxToggleVpvr => "Toggle VPVR Profile",
        CtxToggleHeatmap => "Toggle Liquidity Heatmap",
        CtxRemoveDrawings => "Remove All Drawings",
        CtxChartSettings => "Chart Settings...",
        SymbolSearchTitle => "Symbol Search",
        SymbolSearchHint => "Type symbol (BTCUSDT, ETHUSDT, DOGEUSDT, NVDA...)",
        IndicatorPickerTitle => "Indicators & Pine Script Engine (78 Built-ins)",
        IndSearchHint => "Search 78 indicators (EMA, RSI, Ichimoku, VWAP...)",
        CatAll => "All",
        CatBuiltins => "Built-ins",
        CatAverages => "Averages",
        CatBands => "Bands",
        CatOscillators => "Oscillators",
        CatTrend => "Trend",
        CatVolatility => "Volatility",
        CatVolume => "Volume",
        CatOverlays => "Overlays",
        CatPineScript => "Pine Script",
        BadgeOverlay => "Overlay",
        BadgePane => "Pane",
        PineEditorTitle => "Built-in Pure-K Pine-Subset Editor",
        PineRunAdd => "Run & Add to Chart",
        SettingsTitle => "Chart Settings",
        TabSymbol => "Symbol",
        TabStatusLine => "Status Line",
        TabScales => "Scales & Lines",
        TabCanvas => "Canvas",
        TabTrading => "Trading",
        TabTheme => "Theme",
        CandleColorsHdr => "Candle Body & Wick Colors",
        Bullish => "Bullish",
        Bearish => "Bearish",
        OptHollowUp => "Hollow Up Candles",
        OptHeikinAshi => "Heikin-Ashi Smoothing",
        OptCandleGlow => "Candle Bull/Bear Glow",
        OptPriceLine => "Show Current Price Line",
        OptSessionBg => "Show Session Shading",
        OptVolumeBars => "Show Volume Bars",
        OptLegendRows => "Show Indicator Legend Rows",
        OptCountdown => "Show Bar Countdown Chip",
        OptWatermark => "Show Background Watermark",
        OptLogScale => "Logarithmic Price Scale",
        OptPercentScale => "Percentage Scale (%)",
        OptAutoScale => "Auto-Fit Price Scale",
        OptGridV => "Show Vertical Grid Lines",
        OptGridH => "Show Horizontal Grid Lines",
        OptDarkCanvas => "Dark Canvas Mode",
        OptVolumeHisto => "Show Volume Histogram",
        OptVpvrProfile => "Show VPVR Volume Profile",
        OptDarkTheme => "Dark Theme (#151619)",
        LanguageLabel => "Interface Language",
        ResetDefaults => "Reset Defaults",
        DoneBtn => "Done",
        ShortcutsTitle => "Keyboard Shortcuts",
        ScOpenSearch => "Open Symbol Search",
        ScTrendLine => "Arm Trend Line",
        ScHLine => "Arm Horizontal Line",
        ScFib => "Arm Fib Retracement",
        ScUndo => "Undo Drawing",
        ScRedo => "Redo Drawing",
        ScLogScale => "Toggle Log Scale",
        ScReplay => "Toggle Bar Replay",
        ScClose => "Close Modal / Disarm Tool",
        PanelObjectTree => "Object Tree",
        PanelDataWindow => "Data Window",
        PanelWatchlist => "Watchlist",
        PanelAlerts => "Alerts",
        MainPaneHdr => "MAIN PANE",
        DrawingsHdr => "DRAWINGS",
        NoDrawings => "No drawings on chart",
        IndicatorsHdr => "INDICATORS",
        LblOpen => "Open",
        LblHigh => "High",
        LblLow => "Low",
        LblClose => "Close",
        LblChange => "Change",
        CreateAlertBtn => "+ Create Alert @ Price",
        TipSymbolSearch => "Symbol Search (/)",
        TipChartStyle => "Chart Style (10 styles)",
        TipIndicators => "Indicators & Pine Script (78)",
        TipCompare => "Compare Symbol Overlay",
        TipReplay => "Bar-by-Bar Replay (R)",
        TipUndo => "Undo Drawing (Cmd/Ctrl+Z)",
        TipRedo => "Redo Drawing (Cmd/Ctrl+Y)",
        TipHeatmap => "Liquidity Heatmap",
        TipLayout => "Chart Layout (1x1..4x4)",
        TipScreenshot => "Save PNG Screenshot",
        TipSettings => "Chart Settings",
        TipTheme => "Switch Dark / Light Theme",
        TipLanguage => "Language",
        TipMagnet => "OHLC Magnet Snap",
        TipStayDraw => "Stay in Drawing Mode",
        TipLockAll => "Lock All Drawings",
        TipHideAll => "Hide All Drawings",
        TipClearDrawings => "Remove All Drawings",
        TipShortcuts => "Keyboard Shortcuts",
        ScaleAuto => "auto",
        ScaleLog => "log",
    }
}

fn tr_zh_hans(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "指标",
        Replay => "回放",
        DemoBadge => "演示",
        LiveBadge => "实时",
        UnavailableBadge => "离线",
        Volume => "成交量",
        StyleCandles => "K线图",
        StyleHollowCandles => "空心K线",
        StyleBars => "美国线",
        StyleLine => "折线图",
        StyleLineMarkers => "标记折线",
        StyleStepLine => "阶梯线",
        StyleArea => "面积图",
        StyleBaseline => "基准线",
        StyleColumns => "柱状图",
        StyleHeikinAshi => "平均K线",
        ChartLayoutTitle => "多图布局 (最高 4x4)",
        SyncCrosshair => "十字线",
        SyncSymbol => "品种",
        SyncInterval => "周期",
        SyncRange => "范围",
        SessionRegular => "常规时段 (RTH)",
        SessionExtended => "盘前盘后 (ETH)",
        SessionAll => "全时段",
        CtxResetView => "重置图表视图",
        CtxAddAlert => "添加价格预警",
        CtxToggleLog => "切换对数坐标",
        CtxToggleVpvr => "切换 VPVR 成交分布",
        CtxToggleHeatmap => "切换流动性热力图",
        CtxRemoveDrawings => "清除全部画线",
        CtxChartSettings => "图表设置...",
        SymbolSearchTitle => "品种搜索",
        SymbolSearchHint => "输入代码 (BTCUSDT, ETHUSDT, DOGEUSDT...)",
        IndicatorPickerTitle => "指标与 Pine 脚本引擎 (78 个内置)",
        IndSearchHint => "搜索 78 个指标 (EMA, RSI, Ichimoku...)",
        CatAll => "全部",
        CatBuiltins => "内置",
        CatAverages => "均线",
        CatBands => "通道",
        CatOscillators => "摆动指标",
        CatTrend => "趋势",
        CatVolatility => "波动率",
        CatVolume => "成交量",
        CatOverlays => "主图叠加",
        CatPineScript => "Pine 脚本",
        BadgeOverlay => "主图",
        BadgePane => "副图",
        PineEditorTitle => "内置纯 K Pine 子集脚本编辑器",
        PineRunAdd => "运行并添加到图表",
        SettingsTitle => "图表设置",
        TabSymbol => "品种",
        TabStatusLine => "状态栏",
        TabScales => "坐标与线条",
        TabCanvas => "画布",
        TabTrading => "交易",
        TabTheme => "外观与语言",
        CandleColorsHdr => "K线实体与影线配色",
        Bullish => "看涨",
        Bearish => "看跌",
        OptHollowUp => "空心阳线",
        OptHeikinAshi => "平均 K 线平滑",
        OptCandleGlow => "K线辉光效果",
        OptPriceLine => "显示现价虚线",
        OptSessionBg => "显示时段背景色",
        OptVolumeBars => "显示成交量柱",
        OptLegendRows => "显示指标图例数值",
        OptCountdown => "显示倒计时标签",
        OptWatermark => "显示背景水印",
        OptLogScale => "对数价格坐标",
        OptPercentScale => "百分比坐标 (%)",
        OptAutoScale => "自动适配价格范围",
        OptGridV => "显示纵向网格线",
        OptGridH => "显示横向网格线",
        OptDarkCanvas => "深色画布模式",
        OptVolumeHisto => "显示成交量直方图",
        OptVpvrProfile => "显示 VPVR 筹码分布",
        OptDarkTheme => "深色主题 (#151619)",
        LanguageLabel => "界面语言",
        ResetDefaults => "恢复默认",
        DoneBtn => "完成",
        ShortcutsTitle => "快捷键列表",
        ScOpenSearch => "打开品种搜索",
        ScTrendLine => "绘制趋势线",
        ScHLine => "绘制水平线",
        ScFib => "绘制斐波那契回撤",
        ScUndo => "撤销画线",
        ScRedo => "重做画线",
        ScLogScale => "切换对数坐标",
        ScReplay => "切换逐根回放",
        ScClose => "关闭弹窗 / 取消画线",
        PanelObjectTree => "对象树",
        PanelDataWindow => "数据窗口",
        PanelWatchlist => "自选列表",
        PanelAlerts => "价格预警",
        MainPaneHdr => "主图面板",
        DrawingsHdr => "画线对象",
        NoDrawings => "图表暂无画线",
        IndicatorsHdr => "当前指标",
        LblOpen => "开盘",
        LblHigh => "最高",
        LblLow => "最低",
        LblClose => "收盘",
        LblChange => "涨跌",
        CreateAlertBtn => "+ 在现价创建预警",
        TipSymbolSearch => "品种搜索 (/)",
        TipChartStyle => "图表样式 (10种)",
        TipIndicators => "指标与脚本 (78)",
        TipCompare => "品种叠加对比",
        TipReplay => "逐根K线回放 (R)",
        TipUndo => "撤销画线 (Cmd/Ctrl+Z)",
        TipRedo => "重做画线 (Cmd/Ctrl+Y)",
        TipHeatmap => "流动性热力图",
        TipLayout => "多图布局 (1x1..4x4)",
        TipScreenshot => "保存 PNG 截图",
        TipSettings => "图表设置",
        TipTheme => "切换深色 / 浅色主题",
        TipLanguage => "切换语言",
        TipMagnet => "OHLC 磁吸对齐",
        TipStayDraw => "保持连续画线模式",
        TipLockAll => "锁定全部画线",
        TipHideAll => "隐藏全部画线",
        TipClearDrawings => "清除全部画线",
        TipShortcuts => "快捷键帮助",
        ScaleAuto => "自动",
        ScaleLog => "对数",
    }
}

fn tr_zh_hant(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "指標",
        Replay => "回放",
        DemoBadge => "示範",
        LiveBadge => "即時",
        UnavailableBadge => "離線",
        Volume => "成交量",
        StyleCandles => "K線圖",
        StyleHollowCandles => "空心K線",
        StyleBars => "美國線",
        StyleLine => "折線圖",
        StyleLineMarkers => "標記折線",
        StyleStepLine => "階梯線",
        StyleArea => "面積圖",
        StyleBaseline => "基準線",
        StyleColumns => "柱狀圖",
        StyleHeikinAshi => "平均K線",
        ChartLayoutTitle => "多圖版面 (最高 4x4)",
        SyncCrosshair => "十字線",
        SyncSymbol => "商品",
        SyncInterval => "週期",
        SyncRange => "範圍",
        SessionRegular => "常規時段 (RTH)",
        SessionExtended => "盤前盤後 (ETH)",
        SessionAll => "全時段",
        CtxResetView => "重設圖表視圖",
        CtxAddAlert => "新增價格快訊",
        CtxToggleLog => "切換對數座標",
        CtxToggleVpvr => "切換 VPVR 成交分佈",
        CtxToggleHeatmap => "切換流動性熱力圖",
        CtxRemoveDrawings => "清除全部畫線",
        CtxChartSettings => "圖表設定...",
        SymbolSearchTitle => "商品搜尋",
        SymbolSearchHint => "輸入代碼 (BTCUSDT, ETHUSDT, DOGEUSDT...)",
        IndicatorPickerTitle => "指標與 Pine 腳本引擎 (78 個內建)",
        IndSearchHint => "搜尋 78 個指標 (EMA, RSI, Ichimoku...)",
        CatAll => "全部",
        CatBuiltins => "內建",
        CatAverages => "均線",
        CatBands => "通道",
        CatOscillators => "擺動指標",
        CatTrend => "趨勢",
        CatVolatility => "波動率",
        CatVolume => "成交量",
        CatOverlays => "主圖疊加",
        CatPineScript => "Pine 腳本",
        BadgeOverlay => "主圖",
        BadgePane => "副圖",
        PineEditorTitle => "內建純 K Pine 子集腳本編輯器",
        PineRunAdd => "執行並加入圖表",
        SettingsTitle => "圖表設定",
        TabSymbol => "商品",
        TabStatusLine => "狀態列",
        TabScales => "座標與線條",
        TabCanvas => "畫布",
        TabTrading => "交易",
        TabTheme => "外觀與語言",
        CandleColorsHdr => "K線實體與影線配色",
        Bullish => "看漲",
        Bearish => "看跌",
        OptHollowUp => "空心陽線",
        OptHeikinAshi => "平均 K 線平滑",
        OptCandleGlow => "K線輝光效果",
        OptPriceLine => "顯示現價虛線",
        OptSessionBg => "顯示時段背景色",
        OptVolumeBars => "顯示成交量柱",
        OptLegendRows => "顯示指標圖例數值",
        OptCountdown => "顯示倒數計時標籤",
        OptWatermark => "顯示背景浮水印",
        OptLogScale => "對數價格座標",
        OptPercentScale => "百分比座標 (%)",
        OptAutoScale => "自動適配價格範圍",
        OptGridV => "顯示縱向網格線",
        OptGridH => "顯示橫向網格線",
        OptDarkCanvas => "深色畫布模式",
        OptVolumeHisto => "顯示成交量直方圖",
        OptVpvrProfile => "顯示 VPVR 籌碼分佈",
        OptDarkTheme => "深色主題 (#151619)",
        LanguageLabel => "介面語言",
        ResetDefaults => "恢復預設",
        DoneBtn => "完成",
        ShortcutsTitle => "快捷鍵清單",
        ScOpenSearch => "開啟商品搜尋",
        ScTrendLine => "繪製趨勢線",
        ScHLine => "繪製水平線",
        ScFib => "繪製費氏回撤",
        ScUndo => "復原畫線",
        ScRedo => "重做畫線",
        ScLogScale => "切換對數座標",
        ScReplay => "切換逐根回放",
        ScClose => "關閉視窗 / 取消畫線",
        PanelObjectTree => "物件樹",
        PanelDataWindow => "數據視窗",
        PanelWatchlist => "自選清單",
        PanelAlerts => "價格快訊",
        MainPaneHdr => "主圖面板",
        DrawingsHdr => "畫線物件",
        NoDrawings => "圖表暫無畫線",
        IndicatorsHdr => "目前指標",
        LblOpen => "開盤",
        LblHigh => "最高",
        LblLow => "最低",
        LblClose => "收盤",
        LblChange => "漲跌",
        CreateAlertBtn => "+ 於現價建立快訊",
        TipSymbolSearch => "商品搜尋 (/)",
        TipChartStyle => "圖表樣式 (10種)",
        TipIndicators => "指標與腳本 (78)",
        TipCompare => "商品疊加比較",
        TipReplay => "逐根K線回放 (R)",
        TipUndo => "復原畫線 (Cmd/Ctrl+Z)",
        TipRedo => "重做畫線 (Cmd/Ctrl+Y)",
        TipHeatmap => "流動性熱力圖",
        TipLayout => "多圖版面 (1x1..4x4)",
        TipScreenshot => "儲存 PNG 截圖",
        TipSettings => "圖表設定",
        TipTheme => "切換深色 / 淺色主題",
        TipLanguage => "切換語言",
        TipMagnet => "OHLC 磁吸對齊",
        TipStayDraw => "保持連續畫線模式",
        TipLockAll => "鎖定全部畫線",
        TipHideAll => "隱藏全部畫線",
        TipClearDrawings => "清除全部畫線",
        TipShortcuts => "快捷鍵說明",
        ScaleAuto => "自動",
        ScaleLog => "對數",
    }
}

fn tr_ja(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "インジケーター",
        Replay => "リプレイ",
        DemoBadge => "デモ",
        LiveBadge => "ライブ",
        UnavailableBadge => "オフライン",
        Volume => "出来高",
        StyleCandles => "ローソク足",
        StyleHollowCandles => "中空ローソク足",
        StyleBars => "バー",
        StyleLine => "ライン",
        StyleLineMarkers => "マーカー付きライン",
        StyleStepLine => "ステップライン",
        StyleArea => "エリア",
        StyleBaseline => "ベースライン",
        StyleColumns => "カラム",
        StyleHeikinAshi => "平均足",
        ChartLayoutTitle => "チャートレイアウト (最大 4x4)",
        SyncCrosshair => "十字線",
        SyncSymbol => "銘柄",
        SyncInterval => "時間足",
        SyncRange => "範囲",
        SessionRegular => "通常取引 (RTH)",
        SessionExtended => "時間外取引 (ETH)",
        SessionAll => "全セッション",
        CtxResetView => "チャート表示をリセット",
        CtxAddAlert => "価格アラートを追加",
        CtxToggleLog => "対数スケール切替",
        CtxToggleVpvr => "VPVR 出来高プロファイル切替",
        CtxToggleHeatmap => "流動性ヒートマップ切替",
        CtxRemoveDrawings => "描画をすべて削除",
        CtxChartSettings => "チャート設定...",
        SymbolSearchTitle => "銘柄検索",
        SymbolSearchHint => "シンボルを入力 (BTCUSDT, ETHUSDT...)",
        IndicatorPickerTitle => "インジケーター & Pine エンジン (78種)",
        IndSearchHint => "78個のインジケーターを検索...",
        CatAll => "すべて",
        CatBuiltins => "内蔵",
        CatAverages => "移動平均",
        CatBands => "バンド",
        CatOscillators => "オシレーター",
        CatTrend => "トレンド",
        CatVolatility => "ボラティリティ",
        CatVolume => "出来高",
        CatOverlays => "オーバーレイ",
        CatPineScript => "Pine スクリプト",
        BadgeOverlay => "主図",
        BadgePane => "副図",
        PineEditorTitle => "純 K Pine サブセットエディター",
        PineRunAdd => "実行してチャートに追加",
        SettingsTitle => "チャート設定",
        TabSymbol => "銘柄",
        TabStatusLine => "ステータスライン",
        TabScales => "スケールとライン",
        TabCanvas => "キャンバス",
        TabTrading => "トレーディング",
        TabTheme => "外観と言語",
        CandleColorsHdr => "ローソク足配色",
        Bullish => "陽線",
        Bearish => "陰線",
        OptHollowUp => "中空陽線",
        OptHeikinAshi => "平均足スムージング",
        OptCandleGlow => "ローソク足グロー",
        OptPriceLine => "現在価格ラインを表示",
        OptSessionBg => "セッション背景を表示",
        OptVolumeBars => "出来高バーを表示",
        OptLegendRows => "インジケーター凡例を表示",
        OptCountdown => "カウントダウンを表示",
        OptWatermark => "背景透かしを表示",
        OptLogScale => "対数価格スケール",
        OptPercentScale => "パーセント表示 (%)",
        OptAutoScale => "自動スケール調整",
        OptGridV => "縦グリッド線を表示",
        OptGridH => "横グリッド線を表示",
        OptDarkCanvas => "ダークキャンバス",
        OptVolumeHisto => "出来高ヒストグラム",
        OptVpvrProfile => "VPVR 出来高プロファイル",
        OptDarkTheme => "ダークテーマ (#151619)",
        LanguageLabel => "表示言語",
        ResetDefaults => "初期設定に戻す",
        DoneBtn => "完了",
        ShortcutsTitle => "キーボードショートカット",
        ScOpenSearch => "銘柄検索を開く",
        ScTrendLine => "トレンドライン描画",
        ScHLine => "水平線描画",
        ScFib => "フィボナッチ描画",
        ScUndo => "描画を元に戻す",
        ScRedo => "描画をやり直す",
        ScLogScale => "対数スケール切替",
        ScReplay => "バーリプレイ切替",
        ScClose => "閉じる / ツール解除",
        PanelObjectTree => "オブジェクトツリー",
        PanelDataWindow => "データウィンドウ",
        PanelWatchlist => "ウォッチリスト",
        PanelAlerts => "アラート",
        MainPaneHdr => "メインペイン",
        DrawingsHdr => "描画オブジェクト",
        NoDrawings => "描画はありません",
        IndicatorsHdr => "インジケーター",
        LblOpen => "始値",
        LblHigh => "高値",
        LblLow => "安値",
        LblClose => "終値",
        LblChange => "変動",
        CreateAlertBtn => "+ 現在価格でアラート作成",
        TipSymbolSearch => "銘柄検索 (/)",
        TipChartStyle => "チャートスタイル",
        TipIndicators => "インジケーター (78)",
        TipCompare => "銘柄比較オーバーレイ",
        TipReplay => "リプレイ (R)",
        TipUndo => "元に戻す (Cmd/Ctrl+Z)",
        TipRedo => "やり直す (Cmd/Ctrl+Y)",
        TipHeatmap => "流動性ヒートマップ",
        TipLayout => "レイアウト (1x1..4x4)",
        TipScreenshot => "PNG スクリーンショット保存",
        TipSettings => "チャート設定",
        TipTheme => "ダーク / ライト切替",
        TipLanguage => "言語切替",
        TipMagnet => "マグネット吸着",
        TipStayDraw => "連続描画モード",
        TipLockAll => "全描画をロック",
        TipHideAll => "全描画を非表示",
        TipClearDrawings => "描画をすべて削除",
        TipShortcuts => "ショートカット一覧",
        ScaleAuto => "自動",
        ScaleLog => "対数",
    }
}

fn tr_ko(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "지표",
        Replay => "리플레이",
        DemoBadge => "데모",
        LiveBadge => "실시간",
        UnavailableBadge => "오프라인",
        Volume => "거래량",
        StyleCandles => "캔들",
        StyleHollowCandles => "할로우 캔들",
        StyleBars => "바 차트",
        StyleLine => "라인",
        StyleLineMarkers => "마커 라인",
        StyleStepLine => "스텝 라인",
        StyleArea => "영역",
        StyleBaseline => "베이스라인",
        StyleColumns => "컬럼",
        StyleHeikinAshi => "하이킨 아시",
        ChartLayoutTitle => "차트 레이아웃 (최대 4x4)",
        SyncCrosshair => "십자선",
        SyncSymbol => "심볼",
        SyncInterval => "주기",
        SyncRange => "범위",
        SessionRegular => "정규장 (RTH)",
        SessionExtended => "시간외 (ETH)",
        SessionAll => "전체 세션",
        CtxResetView => "차트 보기 초기화",
        CtxAddAlert => "현재가에 알림 추가",
        CtxToggleLog => "로그 스케일 전환",
        CtxToggleVpvr => "VPVR 매물대 전환",
        CtxToggleHeatmap => "유동성 히트맵 전환",
        CtxRemoveDrawings => "모든 드로잉 삭제",
        CtxChartSettings => "차트 설정...",
        SymbolSearchTitle => "심볼 검색",
        SymbolSearchHint => "심볼 입력 (BTCUSDT, ETHUSDT...)",
        IndicatorPickerTitle => "지표 및 Pine 스크립트 엔진 (78개)",
        IndSearchHint => "78개 지표 검색 (EMA, RSI...)",
        CatAll => "전체",
        CatBuiltins => "기본",
        CatAverages => "이동평균",
        CatBands => "밴드",
        CatOscillators => "오실레이터",
        CatTrend => "추세",
        CatVolatility => "변동성",
        CatVolume => "거래량",
        CatOverlays => "오버레이",
        CatPineScript => "Pine 스크립트",
        BadgeOverlay => "주차트",
        BadgePane => "보조창",
        PineEditorTitle => "내장 순수 K Pine 편집기",
        PineRunAdd => "실행 후 차트에 추가",
        SettingsTitle => "차트 설정",
        TabSymbol => "심볼",
        TabStatusLine => "상태 줄",
        TabScales => "스케일",
        TabCanvas => "캔버스",
        TabTrading => "트레이딩",
        TabTheme => "테마 및 언어",
        CandleColorsHdr => "캔들 및 꼬리 색상",
        Bullish => "상승",
        Bearish => "하락",
        OptHollowUp => "할로우 상승 캔들",
        OptHeikinAshi => "하이킨 아시 평활화",
        OptCandleGlow => "캔들 글로우 효과",
        OptPriceLine => "현재가 라인 표시",
        OptSessionBg => "세션 배경 음영",
        OptVolumeBars => "거래량 바 표시",
        OptLegendRows => "지표 범례 표시",
        OptCountdown => "카운트다운 표시",
        OptWatermark => "배경 워터마크 표시",
        OptLogScale => "로그 가격 스케일",
        OptPercentScale => "백분율 스케일 (%)",
        OptAutoScale => "자동 스케일 맞춤",
        OptGridV => "세로 격자선 표시",
        OptGridH => "가로 격자선 표시",
        OptDarkCanvas => "다크 캔버스 모드",
        OptVolumeHisto => "거래량 히스토그램",
        OptVpvrProfile => "VPVR 거래량 프로필",
        OptDarkTheme => "다크 테마 (#151619)",
        LanguageLabel => "인터페이스 언어",
        ResetDefaults => "기본값 복원",
        DoneBtn => "완료",
        ShortcutsTitle => "단축키 안내",
        ScOpenSearch => "심볼 검색 열기",
        ScTrendLine => "추세선 그리기",
        ScHLine => "수평선 그리기",
        ScFib => "피보나치 되돌림",
        ScUndo => "드로잉 실행 취소",
        ScRedo => "드로잉 다시 실행",
        ScLogScale => "로그 스케일 전환",
        ScReplay => "리플레이 전환",
        ScClose => "닫기 / 도구 해제",
        PanelObjectTree => "오브젝트 트리",
        PanelDataWindow => "데이터 창",
        PanelWatchlist => "관심 목록",
        PanelAlerts => "가격 알림",
        MainPaneHdr => "메인 차트",
        DrawingsHdr => "드로잉",
        NoDrawings => "드로잉이 없습니다",
        IndicatorsHdr => "지표",
        LblOpen => "시가",
        LblHigh => "고가",
        LblLow => "저가",
        LblClose => "종가",
        LblChange => "변동",
        CreateAlertBtn => "+ 현재가에 알림 생성",
        TipSymbolSearch => "심볼 검색 (/)",
        TipChartStyle => "차트 스타일",
        TipIndicators => "지표 및 스크립트 (78)",
        TipCompare => "심볼 비교 오버레이",
        TipReplay => "바 리플레이 (R)",
        TipUndo => "실행 취소 (Cmd/Ctrl+Z)",
        TipRedo => "다시 실행 (Cmd/Ctrl+Y)",
        TipHeatmap => "유동성 히트맵",
        TipLayout => "레이아웃 (1x1..4x4)",
        TipScreenshot => "PNG 스크린샷 저장",
        TipSettings => "차트 설정",
        TipTheme => "다크 / 라이트 전환",
        TipLanguage => "언어 변경",
        TipMagnet => "OHLC 자석 스냅",
        TipStayDraw => "연속 그리기 모드",
        TipLockAll => "모든 드로잉 잠금",
        TipHideAll => "모든 드로잉 숨기기",
        TipClearDrawings => "모든 드로잉 삭제",
        TipShortcuts => "단축키",
        ScaleAuto => "자동",
        ScaleLog => "로그",
    }
}

fn tr_es(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "Indicadores",
        Replay => "Repetición",
        DemoBadge => "DEMO",
        LiveBadge => "VIVO",
        UnavailableBadge => "SIN RED",
        Volume => "Volumen",
        StyleCandles => "Velas",
        StyleHollowCandles => "Velas huecas",
        StyleBars => "Barras",
        StyleLine => "Línea",
        StyleLineMarkers => "Línea con marcadores",
        StyleStepLine => "Línea escalonada",
        StyleArea => "Área",
        StyleBaseline => "Línea base",
        StyleColumns => "Columnas",
        StyleHeikinAshi => "Heikin Ashi",
        ChartLayoutTitle => "DISEÑO DE GRÁFICOS (HASTA 4x4)",
        SyncCrosshair => "Cursor",
        SyncSymbol => "Símbolo",
        SyncInterval => "Intervalo",
        SyncRange => "Rango",
        SessionRegular => "Regular (RTH)",
        SessionExtended => "Extendida (ETH)",
        SessionAll => "Todas las sesiones",
        CtxResetView => "Restablecer vista",
        CtxAddAlert => "Añadir alerta de precio",
        CtxToggleLog => "Alternar escala log",
        CtxToggleVpvr => "Alternar perfil VPVR",
        CtxToggleHeatmap => "Alternar mapa de calor",
        CtxRemoveDrawings => "Eliminar todos los dibujos",
        CtxChartSettings => "Configuración...",
        SymbolSearchTitle => "Buscar símbolo",
        SymbolSearchHint => "Escribe símbolo (BTCUSDT, ETHUSDT...)",
        IndicatorPickerTitle => "Indicadores y Motor Pine (78 incluidos)",
        IndSearchHint => "Buscar 78 indicadores (EMA, RSI...)",
        CatAll => "Todos",
        CatBuiltins => "Integrados",
        CatAverages => "Medias",
        CatBands => "Bandas",
        CatOscillators => "Osciladores",
        CatTrend => "Tendencia",
        CatVolatility => "Volatilidad",
        CatVolume => "Volumen",
        CatOverlays => "Superposición",
        CatPineScript => "Pine Script",
        BadgeOverlay => "Gráfico",
        BadgePane => "Panel",
        PineEditorTitle => "Editor Pine integrado en K puro",
        PineRunAdd => "Ejecutar y añadir",
        SettingsTitle => "Configuración del gráfico",
        TabSymbol => "Símbolo",
        TabStatusLine => "Línea estado",
        TabScales => "Escalas",
        TabCanvas => "Lienzo",
        TabTrading => "Trading",
        TabTheme => "Tema e Idioma",
        CandleColorsHdr => "Colores de velas y mechas",
        Bullish => "Alcista",
        Bearish => "Bajista",
        OptHollowUp => "Velas alcistas huecas",
        OptHeikinAshi => "Suavizado Heikin-Ashi",
        OptCandleGlow => "Brillo de velas",
        OptPriceLine => "Línea de precio actual",
        OptSessionBg => "Sombreado de sesión",
        OptVolumeBars => "Mostrar barras de volumen",
        OptLegendRows => "Mostrar leyendas de indicadores",
        OptCountdown => "Cuenta regresiva de vela",
        OptWatermark => "Marca de agua",
        OptLogScale => "Escala logarítmica",
        OptPercentScale => "Escala porcentual (%)",
        OptAutoScale => "Ajuste automático",
        OptGridV => "Cuadrícula vertical",
        OptGridH => "Cuadrícula horizontal",
        OptDarkCanvas => "Modo lienzo oscuro",
        OptVolumeHisto => "Histograma de volumen",
        OptVpvrProfile => "Perfil de volumen VPVR",
        OptDarkTheme => "Tema oscuro (#151619)",
        LanguageLabel => "Idioma de interfaz",
        ResetDefaults => "Restablecer",
        DoneBtn => "Listo",
        ShortcutsTitle => "Atajos de teclado",
        ScOpenSearch => "Abrir búsqueda de símbolo",
        ScTrendLine => "Línea de tendencia",
        ScHLine => "Línea horizontal",
        ScFib => "Retroceso Fibonacci",
        ScUndo => "Deshacer dibujo",
        ScRedo => "Rehacer dibujo",
        ScLogScale => "Alternar escala log",
        ScReplay => "Alternar repetición",
        ScClose => "Cerrar / Desactivar herramienta",
        PanelObjectTree => "Árbol de objetos",
        PanelDataWindow => "Ventana de datos",
        PanelWatchlist => "Lista de seguimiento",
        PanelAlerts => "Alertas",
        MainPaneHdr => "PANEL PRINCIPAL",
        DrawingsHdr => "DIBUJOS",
        NoDrawings => "Sin dibujos en el gráfico",
        IndicatorsHdr => "INDICADORES",
        LblOpen => "Apertura",
        LblHigh => "Máximo",
        LblLow => "Mínimo",
        LblClose => "Cierre",
        LblChange => "Cambio",
        CreateAlertBtn => "+ Crear alerta de precio",
        TipSymbolSearch => "Buscar símbolo (/)",
        TipChartStyle => "Estilo de gráfico",
        TipIndicators => "Indicadores (78)",
        TipCompare => "Comparar símbolo",
        TipReplay => "Repetición barra a barra (R)",
        TipUndo => "Deshacer",
        TipRedo => "Rehacer",
        TipHeatmap => "Mapa de calor de liquidez",
        TipLayout => "Diseño (1x1..4x4)",
        TipScreenshot => "Guardar captura PNG",
        TipSettings => "Configuración",
        TipTheme => "Cambiar tema oscuro / claro",
        TipLanguage => "Idioma",
        TipMagnet => "Imán OHLC",
        TipStayDraw => "Modo dibujo continuo",
        TipLockAll => "Bloquear dibujos",
        TipHideAll => "Ocultar dibujos",
        TipClearDrawings => "Eliminar dibujos",
        TipShortcuts => "Atajos de teclado",
        ScaleAuto => "auto",
        ScaleLog => "log",
    }
}

fn tr_fr(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "Indicateurs",
        Replay => "Replay",
        DemoBadge => "DÉMO",
        LiveBadge => "DIRECT",
        UnavailableBadge => "HORS LIGNE",
        Volume => "Volume",
        StyleCandles => "Bougies",
        StyleHollowCandles => "Bougies creuses",
        StyleBars => "Barres",
        StyleLine => "Ligne",
        StyleLineMarkers => "Ligne avec marqueurs",
        StyleStepLine => "Ligne en escalier",
        StyleArea => "Aire",
        StyleBaseline => "Ligne de base",
        StyleColumns => "Colonnes",
        StyleHeikinAshi => "Heikin Ashi",
        ChartLayoutTitle => "DISPOSITION (JUSQU'À 4x4)",
        SyncCrosshair => "Réticule",
        SyncSymbol => "Symbole",
        SyncInterval => "Unité",
        SyncRange => "Plage",
        SessionRegular => "Régulière (RTH)",
        SessionExtended => "Étendue (ETH)",
        SessionAll => "Toutes les sessions",
        CtxResetView => "Réinitialiser la vue",
        CtxAddAlert => "Ajouter une alerte",
        CtxToggleLog => "Échelle logarithmique",
        CtxToggleVpvr => "Basculer le profil VPVR",
        CtxToggleHeatmap => "Carte thermique liquidité",
        CtxRemoveDrawings => "Supprimer tous les dessins",
        CtxChartSettings => "Paramètres...",
        SymbolSearchTitle => "Recherche de symbole",
        SymbolSearchHint => "Tapez un symbole (BTCUSDT, ETHUSDT...)",
        IndicatorPickerTitle => "Indicateurs & Moteur Pine (78 intégrés)",
        IndSearchHint => "Rechercher 78 indicateurs...",
        CatAll => "Tous",
        CatBuiltins => "Intégrés",
        CatAverages => "Moyennes",
        CatBands => "Bandes",
        CatOscillators => "Oscillateurs",
        CatTrend => "Tendance",
        CatVolatility => "Volatilité",
        CatVolume => "Volume",
        CatOverlays => "Superposition",
        CatPineScript => "Pine Script",
        BadgeOverlay => "Principal",
        BadgePane => "Volet",
        PineEditorTitle => "Éditeur Pine pur K intégré",
        PineRunAdd => "Exécuter et ajouter",
        SettingsTitle => "Paramètres du graphique",
        TabSymbol => "Symbole",
        TabStatusLine => "Ligne d'état",
        TabScales => "Échelles",
        TabCanvas => "Toile",
        TabTrading => "Trading",
        TabTheme => "Thème & Langue",
        CandleColorsHdr => "Couleurs des bougies et mèches",
        Bullish => "Haussier",
        Bearish => "Baissier",
        OptHollowUp => "Bougies haussières creuses",
        OptHeikinAshi => "Lissage Heikin-Ashi",
        OptCandleGlow => "Lueur des bougies",
        OptPriceLine => "Ligne de prix actuel",
        OptSessionBg => "Ombrage de session",
        OptVolumeBars => "Afficher les volumes",
        OptLegendRows => "Afficher les légendes",
        OptCountdown => "Compte à rebours",
        OptWatermark => "Filigrane d'arrière-plan",
        OptLogScale => "Échelle logarithmique",
        OptPercentScale => "Échelle en pourcentage (%)",
        OptAutoScale => "Ajustement automatique",
        OptGridV => "Grille verticale",
        OptGridH => "Grille horizontale",
        OptDarkCanvas => "Mode toile sombre",
        OptVolumeHisto => "Histogramme de volume",
        OptVpvrProfile => "Profil de volume VPVR",
        OptDarkTheme => "Thème sombre (#151619)",
        LanguageLabel => "Langue de l'interface",
        ResetDefaults => "Réinitialiser",
        DoneBtn => "Terminé",
        ShortcutsTitle => "Raccourcis clavier",
        ScOpenSearch => "Ouvrir la recherche",
        ScTrendLine => "Ligne de tendance",
        ScHLine => "Ligne horizontale",
        ScFib => "Retracement Fibonacci",
        ScUndo => "Annuler le dessin",
        ScRedo => "Rétablir le dessin",
        ScLogScale => "Échelle logarithmique",
        ScReplay => "Mode Replay",
        ScClose => "Fermer / Quitter l'outil",
        PanelObjectTree => "Arborescence",
        PanelDataWindow => "Données",
        PanelWatchlist => "Liste de suivi",
        PanelAlerts => "Alertes",
        MainPaneHdr => "VOLET PRINCIPAL",
        DrawingsHdr => "DESSINS",
        NoDrawings => "Aucun dessin sur le graphique",
        IndicatorsHdr => "INDICATEURS",
        LblOpen => "Ouverture",
        LblHigh => "Plus haut",
        LblLow => "Plus bas",
        LblClose => "Clôture",
        LblChange => "Variation",
        CreateAlertBtn => "+ Créer une alerte",
        TipSymbolSearch => "Recherche de symbole (/)",
        TipChartStyle => "Style de graphique",
        TipIndicators => "Indicateurs (78)",
        TipCompare => "Comparer un symbole",
        TipReplay => "Replay barre par barre (R)",
        TipUndo => "Annuler",
        TipRedo => "Rétablir",
        TipHeatmap => "Carte thermique",
        TipLayout => "Disposition (1x1..4x4)",
        TipScreenshot => "Capture PNG",
        TipSettings => "Paramètres",
        TipTheme => "Thème sombre / clair",
        TipLanguage => "Langue",
        TipMagnet => "Aimant OHLC",
        TipStayDraw => "Rester en mode dessin",
        TipLockAll => "Verrouiller tous les dessins",
        TipHideAll => "Masquer tous les dessins",
        TipClearDrawings => "Supprimer tous les dessins",
        TipShortcuts => "Raccourcis clavier",
        ScaleAuto => "auto",
        ScaleLog => "log",
    }
}

fn tr_de(id: MsgId) -> const u8[:] {
    match id {
        Indicators => "Indikatoren",
        Replay => "Replay",
        DemoBadge => "DEMO",
        LiveBadge => "LIVE",
        UnavailableBadge => "OFFLINE",
        Volume => "Volumen",
        StyleCandles => "Kerzen",
        StyleHollowCandles => "Hohle Kerzen",
        StyleBars => "Balken",
        StyleLine => "Linie",
        StyleLineMarkers => "Linie mit Markern",
        StyleStepLine => "Stufenlinie",
        StyleArea => "Fläche",
        StyleBaseline => "Basislinie",
        StyleColumns => "Säulen",
        StyleHeikinAshi => "Heikin Ashi",
        ChartLayoutTitle => "CHART-LAYOUT (BIS 4x4)",
        SyncCrosshair => "Fadenkreuz",
        SyncSymbol => "Symbol",
        SyncInterval => "Intervall",
        SyncRange => "Bereich",
        SessionRegular => "Regulär (RTH)",
        SessionExtended => "Erweitert (ETH)",
        SessionAll => "Alle Sitzungen",
        CtxResetView => "Ansicht zurücksetzen",
        CtxAddAlert => "Preisalarm hinzufügen",
        CtxToggleLog => "Log-Skala umschalten",
        CtxToggleVpvr => "VPVR-Profil umschalten",
        CtxToggleHeatmap => "Liquiditäts-Heatmap",
        CtxRemoveDrawings => "Alle Zeichnungen löschen",
        CtxChartSettings => "Chart-Einstellungen...",
        SymbolSearchTitle => "Symbolsuche",
        SymbolSearchHint => "Symbol eingeben (BTCUSDT, ETHUSDT...)",
        IndicatorPickerTitle => "Indikatoren & Pine-Engine (78 integriert)",
        IndSearchHint => "78 Indikatoren durchsuchen...",
        CatAll => "Alle",
        CatBuiltins => "Integriert",
        CatAverages => "Gleitend",
        CatBands => "Bänder",
        CatOscillators => "Oszillatoren",
        CatTrend => "Trend",
        CatVolatility => "Volatilität",
        CatVolume => "Volumen",
        CatOverlays => "Overlays",
        CatPineScript => "Pine Script",
        BadgeOverlay => "Overlay",
        BadgePane => "Panel",
        PineEditorTitle => "Integrierter Pure-K Pine-Editor",
        PineRunAdd => "Ausführen & Hinzufügen",
        SettingsTitle => "Chart-Einstellungen",
        TabSymbol => "Symbol",
        TabStatusLine => "Statuszeile",
        TabScales => "Skalen",
        TabCanvas => "Leinwand",
        TabTrading => "Trading",
        TabTheme => "Design & Sprache",
        CandleColorsHdr => "Kerzen- & Dochtfarben",
        Bullish => "Bullisch",
        Bearish => "Bärisch",
        OptHollowUp => "Hohle Aufwärtskerzen",
        OptHeikinAshi => "Heikin-Ashi Glättung",
        OptCandleGlow => "Kerzen-Leuchteffekt",
        OptPriceLine => "Aktuelle Preislinie",
        OptSessionBg => "Sitzungshintergrund",
        OptVolumeBars => "Volumenbalken anzeigen",
        OptLegendRows => "Indikator-Legenden",
        OptCountdown => "Countdown anzeigen",
        OptWatermark => "Wasserzeichen anzeigen",
        OptLogScale => "Logarithmische Skala",
        OptPercentScale => "Prozentskala (%)",
        OptAutoScale => "Automatisch anpassen",
        OptGridV => "Vertikale Gitterlinien",
        OptGridH => "Horizontale Gitterlinien",
        OptDarkCanvas => "Dunkle Leinwand",
        OptVolumeHisto => "Volumenhistogramm",
        OptVpvrProfile => "VPVR-Volumenprofil",
        OptDarkTheme => "Dunkles Design (#151619)",
        LanguageLabel => "Oberflächensprache",
        ResetDefaults => "Zurücksetzen",
        DoneBtn => "Fertig",
        ShortcutsTitle => "Tastenkürzel",
        ScOpenSearch => "Symbolsuche öffnen",
        ScTrendLine => "Trendlinie zeichnen",
        ScHLine => "Horizontale Linie",
        ScFib => "Fibonacci-Retracement",
        ScUndo => "Rückgängig",
        ScRedo => "Wiederholen",
        ScLogScale => "Log-Skala umschalten",
        ScReplay => "Balken-Replay",
        ScClose => "Schließen / Abbrechen",
        PanelObjectTree => "Objektbaum",
        PanelDataWindow => "Datenfenster",
        PanelWatchlist => "Watchlist",
        PanelAlerts => "Alarme",
        MainPaneHdr => "HAUPTFENSTER",
        DrawingsHdr => "ZEICHNUNGEN",
        NoDrawings => "Keine Zeichnungen vorhanden",
        IndicatorsHdr => "INDIKATOREN",
        LblOpen => "Eröffnung",
        LblHigh => "Hoch",
        LblLow => "Tief",
        LblClose => "Schluss",
        LblChange => "Änderung",
        CreateAlertBtn => "+ Preisalarm erstellen",
        TipSymbolSearch => "Symbolsuche (/)",
        TipChartStyle => "Chart-Stil",
        TipIndicators => "Indikatoren (78)",
        TipCompare => "Symbol vergleichen",
        TipReplay => "Balken-Replay (R)",
        TipUndo => "Rückgängig",
        TipRedo => "Wiederholen",
        TipHeatmap => "Liquiditäts-Heatmap",
        TipLayout => "Layout (1x1..4x4)",
        TipScreenshot => "PNG speichern",
        TipSettings => "Einstellungen",
        TipTheme => "Dunkel / Hell wechseln",
        TipLanguage => "Sprache",
        TipMagnet => "OHLC-Magnet",
        TipStayDraw => "Im Zeichenmodus bleiben",
        TipLockAll => "Alle Zeichnungen sperren",
        TipHideAll => "Alle Zeichnungen ausblenden",
        TipClearDrawings => "Alle Zeichnungen löschen",
        TipShortcuts => "Tastenkürzel",
        ScaleAuto => "auto",
        ScaleLog => "log",
    }
}

fn tr(loc: Locale, id: MsgId) -> const u8[:] {
    match loc {
        En     => tr_en(id),
        ZhHans => tr_zh_hans(id),
        ZhHant => tr_zh_hant(id),
        Ja     => tr_ja(id),
        Ko     => tr_ko(id),
        Es     => tr_es(id),
        Fr     => tr_fr(id),
        De     => tr_de(id),
    }
}

fn msg_at_index(i: i64) -> MsgId {
    if i == 0 { return MsgId.Indicators; }
    if i == 1 { return MsgId.Replay; }
    if i == 2 { return MsgId.DemoBadge; }
    if i == 3 { return MsgId.LiveBadge; }
    if i == 4 { return MsgId.Volume; }
    if i == 5 { return MsgId.StyleCandles; }
    if i == 6 { return MsgId.StyleHollowCandles; }
    if i == 7 { return MsgId.StyleBars; }
    if i == 8 { return MsgId.StyleLine; }
    if i == 9 { return MsgId.StyleLineMarkers; }
    if i == 10 { return MsgId.StyleStepLine; }
    if i == 11 { return MsgId.StyleArea; }
    if i == 12 { return MsgId.StyleBaseline; }
    if i == 13 { return MsgId.StyleColumns; }
    if i == 14 { return MsgId.StyleHeikinAshi; }
    if i == 15 { return MsgId.ChartLayoutTitle; }
    if i == 16 { return MsgId.SyncCrosshair; }
    if i == 17 { return MsgId.SyncSymbol; }
    if i == 18 { return MsgId.SyncInterval; }
    if i == 19 { return MsgId.SyncRange; }
    if i == 20 { return MsgId.SessionRegular; }
    if i == 21 { return MsgId.SessionExtended; }
    if i == 22 { return MsgId.SessionAll; }
    if i == 23 { return MsgId.CtxResetView; }
    if i == 24 { return MsgId.CtxAddAlert; }
    if i == 25 { return MsgId.CtxToggleLog; }
    if i == 26 { return MsgId.CtxToggleVpvr; }
    if i == 27 { return MsgId.CtxToggleHeatmap; }
    if i == 28 { return MsgId.CtxRemoveDrawings; }
    if i == 29 { return MsgId.CtxChartSettings; }
    if i == 30 { return MsgId.SymbolSearchTitle; }
    if i == 31 { return MsgId.SymbolSearchHint; }
    if i == 32 { return MsgId.IndicatorPickerTitle; }
    if i == 33 { return MsgId.IndSearchHint; }
    if i == 34 { return MsgId.CatAll; }
    if i == 35 { return MsgId.CatBuiltins; }
    if i == 36 { return MsgId.CatAverages; }
    if i == 37 { return MsgId.CatBands; }
    if i == 38 { return MsgId.CatOscillators; }
    if i == 39 { return MsgId.CatTrend; }
    if i == 40 { return MsgId.CatVolatility; }
    if i == 41 { return MsgId.CatVolume; }
    if i == 42 { return MsgId.CatOverlays; }
    if i == 43 { return MsgId.CatPineScript; }
    if i == 44 { return MsgId.BadgeOverlay; }
    if i == 45 { return MsgId.BadgePane; }
    if i == 46 { return MsgId.PineEditorTitle; }
    if i == 47 { return MsgId.PineRunAdd; }
    if i == 48 { return MsgId.SettingsTitle; }
    if i == 49 { return MsgId.TabSymbol; }
    if i == 50 { return MsgId.TabStatusLine; }
    if i == 51 { return MsgId.TabScales; }
    if i == 52 { return MsgId.TabCanvas; }
    if i == 53 { return MsgId.TabTrading; }
    if i == 54 { return MsgId.TabTheme; }
    if i == 55 { return MsgId.CandleColorsHdr; }
    if i == 56 { return MsgId.Bullish; }
    if i == 57 { return MsgId.Bearish; }
    if i == 58 { return MsgId.OptHollowUp; }
    if i == 59 { return MsgId.OptHeikinAshi; }
    if i == 60 { return MsgId.OptCandleGlow; }
    if i == 61 { return MsgId.OptPriceLine; }
    if i == 62 { return MsgId.OptSessionBg; }
    if i == 63 { return MsgId.OptVolumeBars; }
    if i == 64 { return MsgId.OptLegendRows; }
    if i == 65 { return MsgId.OptCountdown; }
    if i == 66 { return MsgId.OptWatermark; }
    if i == 67 { return MsgId.OptLogScale; }
    if i == 68 { return MsgId.OptPercentScale; }
    if i == 69 { return MsgId.OptAutoScale; }
    if i == 70 { return MsgId.OptGridV; }
    if i == 71 { return MsgId.OptGridH; }
    if i == 72 { return MsgId.OptDarkCanvas; }
    if i == 73 { return MsgId.OptVolumeHisto; }
    if i == 74 { return MsgId.OptVpvrProfile; }
    if i == 75 { return MsgId.OptDarkTheme; }
    if i == 76 { return MsgId.LanguageLabel; }
    if i == 77 { return MsgId.ResetDefaults; }
    if i == 78 { return MsgId.DoneBtn; }
    if i == 79 { return MsgId.ShortcutsTitle; }
    if i == 80 { return MsgId.ScOpenSearch; }
    if i == 81 { return MsgId.ScTrendLine; }
    if i == 82 { return MsgId.ScHLine; }
    if i == 83 { return MsgId.ScFib; }
    if i == 84 { return MsgId.ScUndo; }
    if i == 85 { return MsgId.ScRedo; }
    if i == 86 { return MsgId.ScLogScale; }
    if i == 87 { return MsgId.ScReplay; }
    if i == 88 { return MsgId.ScClose; }
    if i == 89 { return MsgId.PanelObjectTree; }
    if i == 90 { return MsgId.PanelDataWindow; }
    if i == 91 { return MsgId.PanelWatchlist; }
    if i == 92 { return MsgId.PanelAlerts; }
    if i == 93 { return MsgId.MainPaneHdr; }
    if i == 94 { return MsgId.DrawingsHdr; }
    if i == 95 { return MsgId.NoDrawings; }
    if i == 96 { return MsgId.IndicatorsHdr; }
    if i == 97 { return MsgId.LblOpen; }
    if i == 98 { return MsgId.LblHigh; }
    if i == 99 { return MsgId.LblLow; }
    if i == 100 { return MsgId.LblClose; }
    if i == 101 { return MsgId.LblChange; }
    if i == 102 { return MsgId.CreateAlertBtn; }
    if i == 103 { return MsgId.TipSymbolSearch; }
    if i == 104 { return MsgId.TipChartStyle; }
    if i == 105 { return MsgId.TipIndicators; }
    if i == 106 { return MsgId.TipCompare; }
    if i == 107 { return MsgId.TipReplay; }
    if i == 108 { return MsgId.TipUndo; }
    if i == 109 { return MsgId.TipRedo; }
    if i == 110 { return MsgId.TipHeatmap; }
    if i == 111 { return MsgId.TipLayout; }
    if i == 112 { return MsgId.TipScreenshot; }
    if i == 113 { return MsgId.TipSettings; }
    if i == 114 { return MsgId.TipTheme; }
    if i == 115 { return MsgId.TipLanguage; }
    if i == 116 { return MsgId.TipMagnet; }
    if i == 117 { return MsgId.TipStayDraw; }
    if i == 118 { return MsgId.TipLockAll; }
    if i == 119 { return MsgId.TipHideAll; }
    if i == 120 { return MsgId.TipClearDrawings; }
    if i == 121 { return MsgId.TipShortcuts; }
    if i == 122 { return MsgId.ScaleAuto; }
    MsgId.ScaleLog
}

fn push_unique_cp(cps: u32[>..]&, cp: u32) {
    if cp <= 0x00FF { return; }
    for x in cps {
        if x == cp { return; }
    }
    cps.push(cp);
}

fn scan_string_cps(s: const u8[:], cps: u32[>..]&) {
    var i: i64 = 0;
    while i < s.len {
        let cp, step = decode_utf8(s, i);
        push_unique_cp(cps, cp);
        i += step;
    }
}

// Collect compact [lo, hi, ...] Unicode glyph ranges for all non-Latin characters in all 8 locales
// (includes '?' = 0x3F as fallback glyph required by ui::add_font_from_file)
fn collect_cjk_ranges(out_ranges: u32[>..]&) {
    out_ranges.clear();
    var cps: u32[>..] = [];
    for li in 0..LOCALE_COUNT {
        let loc = locale_from_index(li);
        scan_string_cps(locale_short_label(loc), cps);
        scan_string_cps(locale_native_name(loc), cps);
        for mi in 0..(MSG_COUNT + 1) {
            scan_string_cps(tr(loc, msg_at_index(mi)), cps);
        }
    }
    // Insertion sort cps ascending so adjacent codepoints coalesce into compact [lo, hi] runs
    for i in 1..cps.len {
        let key = cps[i];
        var j = i - 1;
        while j >= 0 && cps[j] > key {
            cps[j + 1] = cps[j];
            j -= 1;
        }
        cps[j + 1] = key;
    }
    // Required fallback glyph '?' (0x3F)
    out_ranges.push(0x3F);
    out_ranges.push(0x3F);
    if cps.len == 0 { return; }
    var r_lo = cps[0];
    var r_hi = cps[0];
    for i in 1..cps.len {
        if cps[i] <= r_hi + 1 {
            r_hi = cps[i];
        } else {
            out_ranges.push(r_lo);
            out_ranges.push(r_hi);
            r_lo = cps[i];
            r_hi = cps[i];
        }
    }
    out_ranges.push(r_lo);
    out_ranges.push(r_hi);
}
