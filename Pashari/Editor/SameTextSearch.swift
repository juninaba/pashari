import Foundation

/// Vision can read 髙橋 in one place and 高橋 in another. Compare characters
/// that are written or encoded differently as the same text.
nonisolated struct SameTextSearch {
    private let term: [Character]

    /// `term` and the searched text have already been through `fold`.
    init(for term: [Character]) {
        self.term = term
    }

    func ranges(in text: [Character]) -> [Range<Int>] {
        text.ranges(of: term)
    }

    // MARK: - Characters that are always the same

    /// The first character of each group stands for the others.
    private static let variants: [Character: Character] = {
        let groups = """
        -‐‑‒–—―− '‘’` ,、 高髙 崎﨑嵜 辺邊邉 斎齋斋 斉齊齐 沢澤泽 浜濱濵滨 広廣广 桜櫻樱 島嶋嶌岛 国國 瀬瀨濑
        徳德 吉𠮷 富冨 柳栁 桑桒 恵惠 栄榮荣 真眞 龍竜龙 蔵藏 静靜 清淸 鉄鐵铁 黒黑 横橫 渋澁涩 関關关 穂穗 頼賴赖 遥遙
        薫薰 寿壽 礼禮 実實实 亀龜龟 滝瀧泷 巌巖 稲稻 穣穰 豊豐丰 緑綠绿 桧檜 槙槇 尭堯 晃晄 会會 学學 楽樂乐 気氣气
        円圓圆 医醫 号號 図圖图 団團团 売賣卖 変變变 対對对 県縣县 様樣样 検檢检 権權权 済濟济 声聲 営營营 協协 郷鄕乡 郎郞
        館舘馆 条條 来來 東东 応應应 総總总 経經经 当當 伝傳传 仏佛 弁辯 万萬 与與 両兩两 並竝 乗乘 亜亞亚 児兒儿 写寫
        労勞劳 励勵 勲勳勋 単單单 厳嚴严 参參 双雙 台臺 囲圍围 圧壓压 塩鹽盐 壌壤 壮壯 専專专 将將 尽盡 岳嶽 峡峽 帯帶带
        庁廳厅 弐貳 弥彌 従從从 恒恆 悦悅 戦戰战 戸戶户 択擇择 担擔 拠據据 挙擧举 挿插 数數 旧舊 昼晝 暁曉晓 曽曾 栃櫔
        楼樓 欧歐 歓歡欢 歩步 歳歲岁 毎每 沖冲 涙淚 浅淺 渓溪 湾灣 満滿满 潜潛 瑶瑤 画畫 畳疊 発發发 盗盜 砕碎 禅禪 称稱
        窓窗 粋粹 糸絲 絵繪绘 継繼继 続續续 縄繩绳 聡聰聪 脳腦脑 芸藝艺 荘莊庄 蘭兰 処處处 虫蟲 蛍螢 訳譯译 説說说 読讀读
        諸诸 譲讓 謡謠 賛贊 転轉转 軽輕轻 輔辅 辞辭 逓遞 遅遲迟 酔醉 釈釋 銭錢钱 鋭銳锐 錬鍊 録錄录 陥陷 険險险 陽阳
        雑雜杂 霊靈灵 頬頰 顕顯显 駅驛 駆驅 騒騷 験驗验 髪髮 鶴鹤 鶏鷄鸡 麦麥 黄黃 点點 歯齒 橋桥 藤滕
        """
        var variants: [Character: Character] = [:]
        for group in groups.split(whereSeparator: \.isWhitespace) {
            for variant in group.dropFirst() where variants[variant] == nil { variants[variant] = group.first }
        }
        return variants
    }()

    /// One character on screen can fold into several, such as ㈱ into (株).
    static func fold(_ character: Character) -> [Character] {
        let scalars = character.unicodeScalars.filter { !$0.properties.isVariationSelector }
        let folded = String(String.UnicodeScalarView(scalars)).precomposedStringWithCompatibilityMapping
        // A free-standing accent decomposes into a space and a combining mark.
        guard !folded.isEmpty, !folded.contains(where: \.isWhitespace) else { return [character] }
        return folded.map { variants[$0] ?? $0 }
    }
}
