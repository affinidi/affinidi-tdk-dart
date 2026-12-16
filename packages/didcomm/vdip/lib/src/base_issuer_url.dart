/// Hosts on which a `base_issuer_url` may use plain http, for local
/// development.
const _loopbackHosts = {'localhost', '127.0.0.1', '::1'};

/// Characters that URL parsers read differently, such as a backslash, which
/// some read as a path separator and others as part of the authority.
final _ambiguous = RegExp(r'[\\\s\x00-\x1f\x7f]');

/// The rule [parseBaseIssuerUrl] applies, for error messages and docs.
const baseIssuerUrlRule =
    'an https URL, or http on localhost, with no user info, query, fragment, '
    'backslash or whitespace';

/// Parses a `base_issuer_url` and returns it when it is a web address a
/// holder may open: https, or http on this machine for local development,
/// with a host and no user info, query, fragment, backslash or whitespace.
/// Returns `null` for anything else, such as a file path or an app link.
///
/// The issuer checks the URL before sending it and the holder checks it on
/// receipt, so both apply the same rule.
Uri? parseBaseIssuerUrl(String baseIssuerUrl) {
  if (_ambiguous.hasMatch(baseIssuerUrl)) return null;
  final uri = Uri.tryParse(baseIssuerUrl);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  if (uri.scheme == 'https') return uri;
  if (uri.scheme == 'http' && _loopbackHosts.contains(uri.host)) return uri;
  return null;
}
