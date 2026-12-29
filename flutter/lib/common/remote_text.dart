import '../consts.dart';
import '../models/platform_model.dart';

enum RemoteText {
  original('Speed', 'FPS', 'Delay', 'Target Bitrate', 'Codec', 'Chroma',
      'Transport', 'ms', 'kb', 'kB/s'),
  simplified(
      '速度', '帧率', '延迟', '目标码率', '编解码器', '色度采样', '传输方式', '毫秒', '千比特/秒', '千字节/秒'),
  traditional('速度', '影格率', '延遲', '目標位元率', '編解碼器', '色度取樣', '傳輸方式', '毫秒', '千位元/秒',
      '千位元組/秒');

  const RemoteText(this.speed, this.fps, this.delay, this.bitrate, this.codec,
      this.chroma, this.transport, this.ms, this.rateUnit, this.speedUnit);

  final String speed, fps, delay, bitrate, codec, chroma, transport;
  final String ms, rateUnit, speedUnit;

  static RemoteText get current =>
      resolve(bind.mainGetLocalOption(key: kCommConfKeyLang), localeName);

  // Match src/lang.rs for the default language, including zh_Hant_HK.
  static RemoteText resolve(String saved, String system) {
    final lang =
        (saved.isEmpty || saved == 'default' ? system : saved).toLowerCase();
    if (!lang.startsWith('zh')) return original;
    return !lang.contains('hans') &&
            ['tw', 'hk', 'mo', 'hant'].any(lang.contains)
        ? traditional
        : simplified;
  }

  String speedValue(String value) =>
      this == original ? value : value.replaceFirst('kB/s', speedUnit);

  String get mibUnit => this == original
      ? 'MiB'
      : this == traditional
          ? '百萬位元組'
          : '兆字节';

  String get beta => switch (this) {
        simplified => '测试版',
        traditional => '測試版',
        original => 'beta',
      };

  static final _unit = RegExp(r'(\d|—) (ms|FPS|kbps|B|Ki?B|Mi?B|Gi?B)\b');

  // Only for XN's own metric strings, never for user labels or remote input.
  String metrics(String text, {bool keepTogether = false}) {
    if (this == original) return text;
    return text.replaceAllMapped(_unit, (match) {
      final unit = switch (match[2]) {
        'ms' => ms,
        'FPS' => this == traditional ? '影格/秒' : '帧/秒',
        'kbps' => rateUnit,
        'B' => this == traditional ? '位元組' : '字节',
        'KB' || 'KiB' => this == traditional ? '千位元組' : '千字节',
        'MB' || 'MiB' => mibUnit,
        'GB' || 'GiB' => this == traditional ? '吉位元組' : '吉字节',
        _ => match[2]!,
      };
      if (keepTogether) {
        return '${match[1]}\u00a0${unit.split('').join('\u2060')}';
      }
      return '${match[1]} $unit';
    });
  }

  String fileRate(String size) =>
      this == original ? '$size/s' : '${metrics(size)}/秒';

  String shortcut(String value) {
    if (this == original) return value;
    return value.replaceAllMapped(
        RegExp(r'\bVK_([A-Z0-9_]+)\b', caseSensitive: false), (match) {
      final code = match[1]!.toUpperCase();
      final key = const {
        'LEFT': 'Left',
        'RIGHT': 'Right',
        'UP': 'Up',
        'DOWN': 'Down',
        'ENTER': 'Enter',
        'RETURN': 'Enter',
        'ESCAPE': 'Esc',
        'ESC': 'Esc',
        'PRIOR': 'PgUp',
        'NEXT': 'PgDn',
        'HOME': 'Home',
        'END': 'End',
        'DELETE': 'Del',
        'INSERT': 'Ins',
        'TAB': 'Tab',
        'BACK': 'Backspace',
        'SPACE': 'Space',
        'SNAPSHOT': 'PrtScr',
        'SCROLL': 'ScrollLock',
        'PAUSE': 'Pause',
        'CONTROL': 'Ctrl',
        'SHIFT': 'Shift',
      }[code];
      if (key != null) return keyLabel(key);
      return RegExp(r'^([A-Z0-9]|F([1-9]|1[0-9]|2[0-4]))$').hasMatch(code)
          ? code
          : match[0]!;
    });
  }

  String keyLabel(String key) {
    if (this == original) return key;
    final names = const {
      'Ctrl': ('控制', '控制'),
      'Alt': ('交替', '交替'),
      'Shift': ('上档', '換檔'),
      'Win': ('系统', '系統'),
      'Cmd': ('命令', '指令'),
      'Fn': ('功能', '功能'),
      'Esc': ('退出', '退出'),
      'Tab': ('制表', '定位'),
      'Home': ('行首', '行首'),
      'End': ('行尾', '行尾'),
      'Ins': ('插入', '插入'),
      'Del': ('删除', '刪除'),
      'PgUp': ('上翻页', '上一頁'),
      'PgDn': ('下翻页', '下一頁'),
      'PrtScr': ('截屏', '擷取畫面'),
      'ScrollLock': ('滚动锁定', '捲動鎖定'),
      'Pause': ('暂停', '暫停'),
      'Menu': ('菜单', '選單'),
      'Enter': ('回车', '輸入'),
      'Left': ('向左', '向左'),
      'Right': ('向右', '向右'),
      'Up': ('向上', '向上'),
      'Down': ('向下', '向下'),
      'Space': ('空格', '空白'),
      'Backspace': ('退格', '退格'),
      'Ctrl+C': ('复制', '複製'),
      'Cmd+C': ('复制', '複製'),
      'Ctrl+V': ('粘贴', '貼上'),
      'Cmd+V': ('粘贴', '貼上'),
      'Ctrl+S': ('保存', '儲存'),
      'Cmd+S': ('保存', '儲存'),
    }[key.trim()];
    if (names == null) return key;
    return this == traditional ? names.$2 : names.$1;
  }
}
