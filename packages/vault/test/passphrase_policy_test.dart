import 'dart:convert';
import 'dart:typed_data';

import 'package:affinidi_tdk_vault/affinidi_tdk_vault.dart';
import 'package:test/test.dart';

Uint8List passphraseBytes(String value) =>
    Uint8List.fromList(utf8.encode(value));

void main() {
  group('When validating PassphrasePolicy.standard', () {
    const policy = PassphrasePolicy.standard;

    group('and the passphrase meets every rule', () {
      test('it accepts the passphrase', () {
        expect(
          policy.validate(passphraseBytes('Correct-horse-staple1')),
          isNull,
        );
      });
    });

    group('and the passphrase is shorter than the minimum length', () {
      test('it returns the too-short violation', () {
        expect(
          policy.validate(passphraseBytes('Ab1!')),
          equals(PassphraseViolation.tooShort),
        );
      });
    });

    group('and the passphrase has no uppercase letter', () {
      test('it returns the missing-uppercase violation', () {
        expect(
          policy.validate(passphraseBytes('lowercase-only-1!')),
          equals(PassphraseViolation.missingUppercase),
        );
      });
    });

    group('and the passphrase has no number', () {
      test('it returns the missing-number violation', () {
        expect(
          policy.validate(passphraseBytes('NoNumbersHere!')),
          equals(PassphraseViolation.missingNumber),
        );
      });
    });

    group('and the passphrase has no special character', () {
      test('it returns the missing-special-character violation', () {
        expect(
          policy.validate(passphraseBytes('NoSpecials1234')),
          equals(PassphraseViolation.missingSpecialCharacter),
        );
      });
    });

    group(
      'and the passphrase is a common one dressed up to meet the rules',
      () {
        for (final passphrase in [
          'Password123!',
          'P@ssw0rd1234',
          'Summer2024!!',
          'Welcome2024!!',
          'Qwerty12345!',
          'Affinidi2026!',
          'Trustno1!!!!',
          'Aaaaaaaaaaa1!',
          'Abcdefghij1!',
          'Asdfghjkl12!',
          'Qazwsxedc123!',
        ]) {
          test('it returns the too-common violation for $passphrase', () {
            expect(
              policy.validate(passphraseBytes(passphrase)),
              equals(PassphraseViolation.tooCommon),
            );
          });
        }
      },
    );

    group(
      'and a look-alike sits at the very start or end of a common word',
      () {
        for (final passphrase in [
          'Ch4ng3m3!!!!!',
          'H3ll0!!!!!!!!',
          'Trustn0!!!!!!',
          '1L0v3Y0u!!!!!',
        ]) {
          test('it returns the too-common violation for $passphrase', () {
            expect(
              policy.validate(passphraseBytes(passphrase)),
              equals(PassphraseViolation.tooCommon),
            );
          });
        }
      },
    );

    group(
      'and the passphrase starts with an @ or a \$ before a common word',
      () {
        for (final passphrase in [
          r'$Password123!',
          '@Password123!',
          r'$$Summer2024!',
          '@@Password12!',
        ]) {
          test('it returns the too-common violation for $passphrase', () {
            expect(
              policy.validate(passphraseBytes(passphrase)),
              equals(PassphraseViolation.tooCommon),
            );
          });
        }
      },
    );

    group('and a look-alike sits inside a common word', () {
      for (final passphrase in [
        'Pass@word123!',
        r'Pass$word123!',
        'Sum@mer-2024!',
      ]) {
        test('it returns the too-common violation for $passphrase', () {
          expect(
            policy.validate(passphraseBytes(passphrase)),
            equals(PassphraseViolation.tooCommon),
          );
        });
      }
    });

    group('and a common word is said again with digits between', () {
      for (final passphrase in ['Password1Password!', 'Summer2024Summer!']) {
        test('it returns the too-common violation for $passphrase', () {
          expect(
            policy.validate(passphraseBytes(passphrase)),
            equals(PassphraseViolation.tooCommon),
          );
        });
      }
    });

    group('and a blank Hangul filler sits in or next to a common word', () {
      for (final filler in ['ᅟ', 'ᅠ', 'ㅤ', 'ﾠ']) {
        final name = filler.codeUnitAt(0).toRadixString(16).toUpperCase();
        for (final (where, passphrase) in [
          ('inside', 'Pass${filler}word123!'),
          ('after', 'Password123!$filler'),
          ('before', '${filler}Password123!'),
        ]) {
          test('it returns the too-common violation for U+$name $where', () {
            expect(
              policy.validate(passphraseBytes(passphrase)),
              equals(PassphraseViolation.tooCommon),
            );
          });
        }
      }
    });

    group('and symbols sit inside words that are not common', () {
      for (final passphrase in [
        'Restaurant-Blue-77',
        r'Blue$ky-Harbour-42',
        'Rock&Roll-Forever-9',
        'Mount@in-River-2024',
      ]) {
        test('it accepts $passphrase', () {
          expect(policy.validate(passphraseBytes(passphrase)), isNull);
        });
      }
    });

    group('and the letters are a short run or a short piece repeated', () {
      for (final passphrase in [
        'Abc123456789!',
        'Qwe123456789!',
        'Abababababab1!',
        'Qweqweqweqwe1!',
        'Aaa!11111111',
      ]) {
        test('it returns the too-common violation for $passphrase', () {
          expect(
            policy.validate(passphraseBytes(passphrase)),
            equals(PassphraseViolation.tooCommon),
          );
        });
      }
    });

    group('and a common word or run is said more than once', () {
      for (final passphrase in [
        'PasswordPassword1!',
        'Password-Password1!',
        'P@ssw0rdP@ssw0rd1',
        'Dragon-Dragon-12!',
        'Summer-Summer-2024',
        'Qwerqwerqwer1!',
      ]) {
        test('it returns the too-common violation for $passphrase', () {
          expect(
            policy.validate(passphraseBytes(passphrase)),
            equals(PassphraseViolation.tooCommon),
          );
        });
      }
    });

    group('and a common word is one of several', () {
      test('it accepts the passphrase', () {
        expect(
          policy.validate(passphraseBytes('Summer-Garden-Tiger-42')),
          isNull,
        );
      });
    });

    group('and a common word sits next to a word in another script', () {
      for (final passphrase in [
        'Привет-Summer-2024!',
        'Summer-Привет-2024!',
        '東京-Summer-2024!!',
        'Hello-2024-Привет!',
        '\u{20000}-Summer-2024!',
      ]) {
        test('it accepts $passphrase', () {
          expect(policy.validate(passphraseBytes(passphrase)), isNull);
        });
      }
    });

    group('and a violation is mapped to a localized message', () {
      test('it exposes a stable code', () {
        expect(PassphraseViolation.tooShort.code, equals('too_short'));
        expect(PassphraseViolation.tooCommon.code, equals('too_common'));
      });
    });

    group('and the passphrase holds bytes that are not valid UTF-8', () {
      test('it still checks the readable part for a common word', () {
        expect(
          policy.validate(
            Uint8List.fromList([...utf8.encode('Password123!'), 0xff]),
          ),
          equals(PassphraseViolation.tooCommon),
        );
      });
    });

    group('and the passphrase is very long', () {
      for (final long in ['a${'1' * 100000}B!', '${'1' * 100000}aB!']) {
        test('it checks it in linear time', () {
          final stopwatch = Stopwatch()..start();
          expect(policy.validate(passphraseBytes(long)), isNull);
          expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
        });
      }
    });
  });

  group('When validating a custom PassphrasePolicy', () {
    const policy = PassphrasePolicy(minLength: 16);

    test('it refuses common passphrases by default', () {
      expect(
        policy.validate(passphraseBytes('Password12345678!')),
        equals(PassphraseViolation.tooCommon),
      );
    });
  });

  group('When validating PassphrasePolicy with common passphrases allowed', () {
    const policy = PassphrasePolicy(rejectCommon: false);

    test('it accepts a common passphrase that meets the other rules', () {
      expect(policy.validate(passphraseBytes('Password123!')), isNull);
    });
  });

  group('When validating PassphrasePolicy with rules disabled', () {
    const policy = PassphrasePolicy(
      requireUppercase: false,
      requireNumber: false,
      requireSpecialCharacter: false,
      rejectCommon: false,
    );

    group('and the passphrase meets the minimum length', () {
      test('it only enforces that minimum length', () {
        expect(policy.validate(passphraseBytes('all-lowercase-plain')), isNull);
      });
    });

    group('and only the common-passphrase rule is left at its default', () {
      const defaultCommon = PassphrasePolicy(
        requireUppercase: false,
        requireNumber: false,
        requireSpecialCharacter: false,
      );

      test('it still refuses a common passphrase', () {
        expect(
          defaultCommon.validate(passphraseBytes('passwordpassword')),
          equals(PassphraseViolation.tooCommon),
        );
      });
    });

    group('and multibyte characters do not meet the minimum length', () {
      test('it counts UTF-8 code points rather than bytes', () {
        expect(
          policy.validate(passphraseBytes('🔐🔐🔐')),
          equals(PassphraseViolation.tooShort),
        );
      });
    });
  });
}
