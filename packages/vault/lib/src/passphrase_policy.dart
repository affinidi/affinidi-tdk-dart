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
  /// rules, such as `Password123!`, or a run of repeated or adjacent keys,
  /// alone or said more than once.
  tooCommon('too_common');

  /// Creates a [PassphraseViolation].
  const PassphraseViolation(this.code);

  /// Stable code that consumers can map to a localized message.
  final String code;
}

/// The rules a backup passphrase must satisfy.
///
/// This is the single source of truth for passphrase strength, shared by the
/// toolkit and its consumers. Each rule can be toggled independently, and extra
/// rules (a blocklist, an entropy check) can be added here later without
/// changing any caller.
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
  /// meets the other rules is removed: digits and symbols at either end, and
  /// the usual look-alike substitutions such as `@` for `a` or `0` for `o`.
  ///
  /// A look-alike right next to the word may be a substituted letter rather
  /// than decoration (`Ch4ng3m3!!!` is `changeme`, `1L0v3Y0u!` is `iloveyou`),
  /// so up to [_maxEdgeLookAlikes] of them at each end are also tried as
  /// letters. That is at most 25 candidates, so the cost stays linear in the
  /// length.
  static bool _isCommon(Uint8List passphrase) {
    // Undecodable bytes become U+FFFD, so the check still runs on the rest.
    final text = utf8.decode(passphrase, allowMalformed: true).toLowerCase();
    final start = _decorationStart(text);
    final end = _decorationEnd(text, start);
    for (var j = 0; j <= _maxEdgeLookAlikes && j <= start; j++) {
      if (j > 0 && !_lookAlikes.containsKey(text[start - j])) break;
      for (var k = 0; k <= _maxEdgeLookAlikes && end + k <= text.length; k++) {
        if (k > 0 && !_lookAlikes.containsKey(text[end + k - 1])) break;
        if (_isCommonCore(_core(text, start - j, end + k))) return true;
      }
    }
    return false;
  }

  static const _maxEdgeLookAlikes = 4;

  /// The letters of `text[from, to)` after undoing look-alikes.
  static String _core(String text, int from, int to) {
    final core = StringBuffer();
    for (var i = from; i < to; i++) {
      final char = text[i];
      final letter = _lookAlikes[char] ?? char;
      if (_letter.hasMatch(letter)) core.write(letter);
    }
    return core.toString();
  }

  static bool _isCommonCore(String word) {
    if (word.isEmpty) return false;
    if (_isCommonWordOrRun(word)) return true;
    // The same common word or run said more than once, such as
    // `passwordpassword`, is as easy to guess as the word itself.
    final unit = _repeatedUnit(word);
    return unit.length < word.length && _isCommonWordOrRun(unit);
  }

  static bool _isCommonWordOrRun(String word) {
    if (_commonWords.contains(word)) return true;
    if (word.length >= 4 && word.split('').toSet().length == 1) return true;
    return word.length >= 4 && _runs.any((run) => run.contains(word));
  }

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

  /// Where the word starts once digits and symbols are removed from the front:
  /// everything but letters, `@` and `$` (look-alikes for `a` and `s`).
  static int _decorationStart(String text) {
    var start = 0;
    while (start < text.length && !_keptAtStart(text.codeUnitAt(start))) {
      start++;
    }
    return start;
  }

  /// Where the word ends once everything but letters is removed from the back.
  static int _decorationEnd(String text, int start) {
    var end = text.length;
    while (end > start && !_isLowerLetter(text.codeUnitAt(end - 1))) {
      end--;
    }
    return end;
  }

  static bool _isLowerLetter(int unit) => unit >= 0x61 && unit <= 0x7a;

  static bool _keptAtStart(int unit) =>
      _isLowerLetter(unit) || unit == 0x40 || unit == 0x24;

  static final _letter = RegExp('[a-z]');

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

  /// Keyboard rows and the alphabet: a passphrase that is a stretch of one
  /// of these is a run of adjacent keys.
  static const _runs = [
    'qwertyuiop',
    'asdfghjkl',
    'zxcvbnm',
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
