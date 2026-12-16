import 'dart:convert';
import 'dart:typed_data';

/// A rule that a passphrase failed to satisfy.
enum PassphraseViolation {
  /// The passphrase is shorter than the configured minimum length.
  tooShort('too_short'),

  /// The passphrase does not contain an uppercase letter.
  missingUppercase('missing_uppercase'),

  /// The passphrase does not contain a number.
  missingNumber('missing_number'),

  /// The passphrase does not contain a special character.
  missingSpecialCharacter('missing_special_character'),

  /// The passphrase is a common one with characters added to meet the other
  /// rules, such as `Password123!`: a common word, a stretch of a keyboard
  /// row or column or of the alphabet, or one of these or a piece of up to
  /// three letters said more than once.
  tooCommon('too_common');

  /// Creates a [PassphraseViolation].
  const PassphraseViolation(this.code);

  /// Stable code that consumers can map to a localized message.
  final String code;
}

/// The rules a backup passphrase must satisfy.
///
/// This is the single source of truth for passphrase strength, shared by the
/// toolkit and its consumers. Each rule can be toggled independently. A new
/// rule adds a [PassphraseViolation] value, which consumers that map
/// violations to messages must handle.
class PassphrasePolicy {
  /// Creates a [PassphrasePolicy].
  const PassphrasePolicy({
    this.minLength = 12,
    this.requireUppercase = true,
    this.requireNumber = true,
    this.requireSpecialCharacter = true,
    this.rejectCommon = true,
  });

  /// The default policy applied by the backup service.
  static const PassphrasePolicy standard = PassphrasePolicy();

  /// Minimum number of UTF-8 code points required.
  final int minLength;

  /// Whether at least one uppercase letter (A-Z) is required.
  final bool requireUppercase;

  /// Whether at least one number (0-9) is required.
  final bool requireNumber;

  /// Whether at least one non-alphanumeric character is required.
  final bool requireSpecialCharacter;

  /// Whether common passphrases are refused, even when they meet the other
  /// rules. A backup is open to an offline guessing attack, and guessing
  /// tools try these first.
  final bool rejectCommon;

  /// Returns `null` when [passphrase] satisfies the policy, or the first rule
  /// it violates.
  PassphraseViolation? validate(Uint8List passphrase) {
    if (_utf8CodePointLength(passphrase) < minLength) {
      return PassphraseViolation.tooShort;
    }
    if (requireUppercase && !passphrase.any(_isUppercase)) {
      return PassphraseViolation.missingUppercase;
    }
    if (requireNumber && !passphrase.any(_isNumber)) {
      return PassphraseViolation.missingNumber;
    }
    if (requireSpecialCharacter &&
        !passphrase.any((byte) => !_isAsciiAlphanumeric(byte))) {
      return PassphraseViolation.missingSpecialCharacter;
    }
    if (rejectCommon && _isCommon(passphrase)) {
      return PassphraseViolation.tooCommon;
    }
    return null;
  }

  /// Whether [passphrase] is a common word or run once the decoration that
  /// meets the other rules is removed: everything but letters at either end,
  /// and the usual look-alike substitutions such as `@` for `a` or `0` for
  /// `o`. A letter is a letter in any script, so a word in another script is
  /// part of the passphrase, not decoration.
  ///
  /// A look-alike right next to the word may be a substituted letter rather
  /// than decoration (`Ch4ng3m3!!!` is `changeme`, `1L0v3Y0u!` is `iloveyou`,
  /// `$Password1!` is `password`), so up to [_maxEdgeLookAlikes] of them at
  /// each end are also tried as letters. A look-alike inside the word may be
  /// decoration instead (`Pass@word1!` is `password`, not `passaword`), so
  /// the letters alone are one more candidate. That is at most 26
  /// candidates, so the cost stays linear in the length.
  static bool _isCommon(Uint8List passphrase) {
    // Undecodable bytes become U+FFFD, so the check still runs on the rest.
    // One entry per code point, so a letter outside the Basic Multilingual
    // Plane stays one letter.
    final chars = utf8
        .decode(passphrase, allowMalformed: true)
        .toLowerCase()
        .runes
        .map(String.fromCharCode)
        .toList(growable: false);
    final start = _decorationStart(chars);
    final end = _decorationEnd(chars, start);
    for (var j = 0; j <= _maxEdgeLookAlikes && j <= start; j++) {
      if (j > 0 && !_lookAlikes.containsKey(chars[start - j])) break;
      for (var k = 0; k <= _maxEdgeLookAlikes && end + k <= chars.length; k++) {
        if (k > 0 && !_lookAlikes.containsKey(chars[end + k - 1])) break;
        if (_isCommonCore(_core(chars, start - j, end + k))) return true;
      }
    }
    return _isCommonWordOrRepeat(_lettersOnly(chars, start, end));
  }

  static const _maxEdgeLookAlikes = 4;

  /// The shortest stretch of a run, and the longest piece that is refused
  /// whenever it is said more than once.
  static const _shortRun = 3;

  /// The letters of `chars[from, to)` after undoing look-alikes.
  static String _core(List<String> chars, int from, int to) {
    final core = StringBuffer();
    for (var i = from; i < to; i++) {
      final letter = _lookAlikes[chars[i]] ?? chars[i];
      if (_isLetter(letter)) core.write(letter);
    }
    return core.toString();
  }

  /// The letters of `chars[from, to)`, with everything else dropped.
  static String _lettersOnly(List<String> chars, int from, int to) {
    final letters = StringBuffer();
    for (var i = from; i < to; i++) {
      if (_isLetter(chars[i])) letters.write(chars[i]);
    }
    return letters.toString();
  }

  /// Whether [word] is a common word, or one said more than once, such as
  /// `summersummer` from `Summer2024Summer!`.
  static bool _isCommonWordOrRepeat(String word) {
    if (word.isEmpty) return false;
    if (_commonWords.contains(word)) return true;
    final unit = _repeatedUnit(word);
    return unit.length != word.length && _commonWords.contains(unit);
  }

  static bool _isCommonCore(String word) {
    if (_isCommonWordOrRun(word)) return true;
    if (word.runes.length < _shortRun) return false;
    // The same common word or run said more than once, such as
    // `passwordpassword`, is as easy to guess as the word itself, and so is
    // a piece of up to three letters said again and again (`aaa`, `ababab`).
    final unit = _repeatedUnit(word);
    if (unit.length == word.length) return false;
    return unit.runes.length <= _shortRun || _isCommonWordOrRun(unit);
  }

  static bool _isCommonWordOrRun(String word) =>
      _commonWords.contains(word) ||
      (word.length >= _shortRun && _runs.any((run) => run.contains(word)));

  /// The shortest piece that [word] is made of when it is that piece
  /// repeated, such as `dragon` for `dragondragon`, or [word] itself. Linear
  /// in the length: the period comes from the longest prefix that is also a
  /// suffix.
  static String _repeatedUnit(String word) {
    final border = List<int>.filled(word.length, 0);
    for (var i = 1, k = 0; i < word.length; i++) {
      while (k > 0 && word[i] != word[k]) {
        k = border[k - 1];
      }
      if (word[i] == word[k]) k++;
      border[i] = k;
    }
    final period = word.length - border[word.length - 1];
    return word.length % period == 0 ? word.substring(0, period) : word;
  }

  /// Where the word starts once everything but letters is removed from the
  /// front.
  static int _decorationStart(List<String> chars) {
    var start = 0;
    while (start < chars.length && !_isLetter(chars[start])) {
      start++;
    }
    return start;
  }

  /// Where the word ends once everything but letters is removed from the back.
  static int _decorationEnd(List<String> chars, int start) {
    var end = chars.length;
    while (end > start && !_isLetter(chars[end - 1])) {
      end--;
    }
    return end;
  }

  /// Whether [char], one lowercased code point, is a letter in any script.
  /// The Hangul fillers count as letters in Unicode but show as blank, so
  /// they are decoration here, like a space.
  static bool _isLetter(String char) {
    final unit = char.codeUnitAt(0);
    if (unit < 0x80) return unit >= 0x61 && unit <= 0x7a;
    if (_blankLetters.contains(unit)) return false;
    return _letter.hasMatch(char);
  }

  static final _letter = RegExp(r'\p{L}', unicode: true);

  /// Hangul choseong and jungseong fillers, Hangul filler and halfwidth
  /// Hangul filler.
  static const _blankLetters = {0x115f, 0x1160, 0x3164, 0xffa0};

  static const _lookAlikes = {
    '@': 'a',
    '4': 'a',
    '3': 'e',
    '1': 'i',
    '!': 'i',
    '0': 'o',
    r'$': 's',
    '5': 's',
    '7': 't',
  };

  /// Keyboard rows and columns and the alphabet: a passphrase that is a
  /// stretch of one of these is a run of adjacent keys.
  static const _runs = [
    'qwertyuiop',
    'asdfghjkl',
    'zxcvbnm',
    'qazwsxedcrfvtgbyhnujmikolp',
    'abcdefghijklmnopqrstuvwxyz',
    'zyxwvutsrqponmlkjihgfedcba',
  ];

  /// Words that guessing tools try first, as they appear most often in
  /// breached password lists, plus names a user of this toolkit might pick.
  static const _commonWords = {
    'password',
    'passphrase',
    'passwort',
    'welcome',
    'qwerty',
    'qwertyuiop',
    'admin',
    'administrator',
    'letmein',
    'iloveyou',
    'monkey',
    'dragon',
    'sunshine',
    'princess',
    'football',
    'baseball',
    'soccer',
    'hockey',
    'master',
    'shadow',
    'superman',
    'batman',
    'trustno',
    'secret',
    'changeme',
    'default',
    'login',
    'hello',
    'freedom',
    'whatever',
    'starwars',
    'pokemon',
    'computer',
    'internet',
    'michael',
    'jennifer',
    'jordan',
    'hunter',
    'ranger',
    'buster',
    'tigger',
    'charlie',
    'daniel',
    'thomas',
    'jessica',
    'ashley',
    'killer',
    'matrix',
    'mustang',
    'maggie',
    'ginger',
    'pepper',
    'guitar',
    'purple',
    'orange',
    'banana',
    'cookie',
    'chocolate',
    'cheese',
    'flower',
    'lovely',
    'angel',
    'family',
    'friends',
    'happy',
    'summer',
    'winter',
    'spring',
    'autumn',
    'january',
    'february',
    'march',
    'april',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
    'test',
    'testing',
    'temp',
    'user',
    'guest',
    'root',
    'access',
    'account',
    'google',
    'facebook',
    'microsoft',
    'apple',
    'samsung',
    'iphone',
    'android',
    'bitcoin',
    'crypto',
    'wallet',
    'vault',
    'backup',
    'affinidi',
    'company',
    'office',
    'london',
    'paris',
  };

  static bool _isUppercase(int byte) => byte >= 0x41 && byte <= 0x5a;

  static bool _isNumber(int byte) => byte >= 0x30 && byte <= 0x39;

  static int _utf8CodePointLength(Uint8List bytes) =>
      bytes.where((byte) => byte & 0xc0 != 0x80).length;

  static bool _isAsciiAlphanumeric(int byte) =>
      _isUppercase(byte) || (byte >= 0x61 && byte <= 0x7a) || _isNumber(byte);
}
