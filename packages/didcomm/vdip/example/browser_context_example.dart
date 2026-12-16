import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:affinidi_tdk_didcomm_mediator_client/affinidi_tdk_didcomm_mediator_client.dart';
import 'package:affinidi_tdk_vdip/affinidi_tdk_vdip.dart';
import 'package:ssi/ssi.dart';
import 'package:uuid/uuid.dart';

import '../../../integration_tests/test/test_config.dart';

/// This example demonstrates the complete browser context switch flow with real HTTP servers:
///
/// Flow:
/// 1. Holder requests a credential from Issuer
/// 2. Issuer responds with a Switch Context message containing a verification URL
/// 3. Holder builds a browser context URL and simulates opening it
/// 4. The URL redirects to a Verification Server (3rd party) with a simple HTML page
/// 5. User clicks a button to submit verification data (boolean)
/// 6. Verification Server sends the result back to Issuer Server
/// 7. Issuer validates the verification and issues the credential
/// 8. Holder receives the credential
///
/// Two servers are created:
/// - Issuer Server (port 8080): Handles verification callbacks, only from
///   the Verification Server
/// - Verification Server (port 8081): Displays verification UI and reports
///   the user's decision to the Issuer Server

// Run commands below in your terminal to generate keys:
// openssl ecparam -name prime256v1 -genkey -noout -out example/keys/alice_private_key.pem
// openssl ecparam -name prime256v1 -genkey -noout -out example/keys/bob_private_key.pem

// Create and run a DIDComm mediator and copy its DID into example/mediator/mediator_did.txt

// Storage for pending verification requests
final Map<String, VerificationRequest> pendingVerifications = {};

/// The header the Verification Server sends its secret in.
const callbackSecretHeader = 'x-verification-secret';

/// Creates the secret that the Verification Server and the Issuer Server
/// share. The browser never sees it.
String newCallbackSecret() {
  final random = Random.secure();
  return base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256)));
}

/// Whether the [callbackSecretHeader] values are exactly [callbackSecret].
///
/// Only the Verification Server knows the secret, so a browser or another
/// caller cannot report a verification result to the Issuer Server.
bool isFromVerificationServer(
  List<String>? headerValues,
  String callbackSecret,
) {
  if (headerValues == null || headerValues.length != 1) {
    return false;
  }
  final presented = utf8.encode(headerValues.single);
  final expected = utf8.encode(callbackSecret);
  if (presented.length != expected.length) {
    return false;
  }
  var difference = 0;
  for (var i = 0; i < expected.length; i++) {
    difference |= presented[i] ^ expected[i];
  }
  return difference == 0;
}

/// Takes the pending verification for [nonce] out of the store.
///
/// Returns null when there is none, or when another callback already took
/// it, so each verification issues at most one credential.
VerificationRequest? takePendingVerification(String nonce) =>
    pendingVerifications.remove(nonce);

class VerificationRequest {
  final String nonce;
  final String threadId;
  final String holderDid;
  final String email;

  VerificationRequest({
    required this.nonce,
    required this.threadId,
    required this.holderDid,
    required this.email,
  });
}

Future<void> main() async {
  final config = await TestConfig.configureTestFiles(
    packageDirectoryName: 'vdip',
  );

  final mediatorDid = await readDid(config.mediatorDidPath);
  final mediatorDidDocument = await UniversalDIDResolver.defaultResolver
      .resolveDid(mediatorDid);

  // Initialize Issuer
  final issuerKeyStore = InMemoryKeyStore();
  final issuerWallet = PersistentWallet(issuerKeyStore);
  final issuerDidManager = DidKeyManager(
    wallet: issuerWallet,
    store: InMemoryDidStore(),
  );

  final issuerKeyId = 'issuer-key-1';
  final issuerPrivateKeyBytes = await extractPrivateKeyBytes(
    config.alicePrivateKeyPath,
  );

  await issuerKeyStore.set(
    issuerKeyId,
    StoredKey(keyType: KeyType.p256, privateKeyBytes: issuerPrivateKeyBytes),
  );

  await issuerDidManager.addVerificationMethod(issuerKeyId);

  final issuerSigner = await issuerDidManager.getSigner(
    issuerDidManager.assertionMethod.first,
  );

  // Initialize Holder
  final holderKeyStore = InMemoryKeyStore();
  final holderWallet = PersistentWallet(holderKeyStore);
  final holderDidManager = DidKeyManager(
    wallet: holderWallet,
    store: InMemoryDidStore(),
  );

  final holderKeyId = 'holder-key-1';
  final holderPrivateKeyBytes = await extractPrivateKeyBytes(
    config.bobPrivateKeyPath,
  );

  await holderKeyStore.set(
    holderKeyId,
    StoredKey(keyType: KeyType.p256, privateKeyBytes: holderPrivateKeyBytes),
  );

  await holderDidManager.addVerificationMethod(holderKeyId);

  final holderSigner = await holderDidManager.getSigner(
    holderDidManager.assertionMethod.first,
  );

  // Configure ACLs
  await Future.wait([
    config.configureAcl(
      mediatorDidDocument: mediatorDidDocument,
      didManager: issuerDidManager,
      theirDids: [holderSigner.did],
    ),
    config.configureAcl(
      mediatorDidDocument: mediatorDidDocument,
      didManager: holderDidManager,
      theirDids: [issuerSigner.did],
    ),
  ]);

  // Initialize VDIP issuer
  final vdipIssuer = await VdipIssuer.init(
    mediatorDidDocument: mediatorDidDocument,
    didManager: issuerDidManager,
    featureDisclosures: FeatureDiscoveryHelper.vdipIssuerDisclosures,
    authorizationProvider: await AffinidiAuthorizationProvider.init(
      mediatorDidDocument: mediatorDidDocument,
      didManager: issuerDidManager,
    ),
    clientOptions: const AffinidiClientOptions(),
  );

  // Start servers. The Verification Server proves itself to the Issuer
  // Server with this secret.
  final callbackSecret = newCallbackSecret();
  final issuerServer = await startIssuerServer(
    vdipIssuer: vdipIssuer,
    issuerSigner: issuerSigner,
    callbackSecret: callbackSecret,
  );
  final verificationServer = await startVerificationServer(
    callbackSecret: callbackSecret,
  );

  print('\nServers started:');
  print('   - Issuer Server: http://localhost:8080');
  print('   - Verification Server: http://localhost:8081');
  print('\n');

  final vdipHolder = await VdipHolder.init(
    mediatorDidDocument: mediatorDidDocument,
    didManager: holderDidManager,
    authorizationProvider: await AffinidiAuthorizationProvider.init(
      mediatorDidDocument: mediatorDidDocument,
      didManager: holderDidManager,
    ),
    clientOptions: const AffinidiClientOptions(),
  );

  // Set up Holder message listeners
  vdipHolder.listenForIncomingMessages(
    onDiscloseMessage: (message) async {
      prettyPrint('Holder: Received Feature Disclose Message', object: message);

      await vdipHolder.requestCredential(
        issuerDid: issuerSigner.did,
        options: RequestCredentialsOptions(
          proposalId: 'proposal_browser_verification',
          credentialMeta: CredentialMeta(data: {'email': 'holder@example.com'}),
        ),
      );
    },
    onSwitchContext: (message) async {
      prettyPrint('Holder: Received Switch Context Message', object: message);

      // The issuer chooses base_issuer_url, and the holder refuses one that
      // is not https or loopback http. Handle that here: this example
      // passes no onError, so an error escaping the callback would end the
      // process.
      final String verificationUrl;
      try {
        verificationUrl = await vdipHolder.buildBrowserContextUrl(
          switchContextMessage: message,
        );
      } catch (error) {
        print('Holder: Refused the switch context: $error\n');
        return;
      }

      // The URL carries the holder token, so print it without the token.
      final redactedUrl = Uri.parse(
        verificationUrl,
      ).replace(queryParameters: {'token': 'REDACTED'}).toString();
      prettyPrint(
        'Holder: Browser context URL built',
        object: {'url': redactedUrl},
      );

      print('\n${'=' * 80}');
      print('BROWSER OPEN');
      print('   $redactedUrl');
      print('=' * 80 + '\n');

      /// Opens verification URL in the browser. buildBrowserContextUrl
      /// returns only https or loopback http URLs.
      var opened = false;
      try {
        opened = (await Process.run('open', [verificationUrl])).exitCode == 0;
      } on ProcessException {
        opened = false;
      }
      if (!opened) {
        print(
          'Holder: Could not open a browser. Open this URL by hand; it '
          'carries the holder token, valid for 15 minutes:\n'
          '   $verificationUrl\n',
        );
      }

      print(
        'Holder: Sending credential request with nonce from context switch\n',
      );
    },
    onCredentialsIssuanceResponse: (message) async {
      prettyPrint('Holder: CREDENTIAL RECEIVED!', object: message);

      print('\n${'=' * 80}');
      print('SUCCESS! The complete flow is finished:');
      print('  1. Holder requested credential');
      print('  2. Issuer sent switch context');
      print('  3. Browser verification completed');
      print('  4. Issuer validated and issued credential');
      print('  5. Holder received credential');
      print('=' * 80 + '\n');

      // Clean up
      await Future<void>.delayed(const Duration(seconds: 2));
      await issuerServer.close();
      await verificationServer.close();
      await ConnectionPool.instance.stopConnections();
      exit(0);
    },
    onProblemReport: (message) {
      prettyPrint('Holder: Problem occurred', object: message);
    },
  );

  // Set up Issuer message listeners
  vdipIssuer.listenForIncomingMessages(
    onFeatureQuery: (message) async {
      prettyPrint('Issuer: Received Feature Query', object: message);

      await vdipIssuer.disclose(queryMessage: message);
    },
    onRequestToIssueCredential:
        ({
          required message,
          holderDidFromAssertion,
          assertionValidationResult,
          challenge,
        }) async {
          prettyPrint(
            'Issuer: Received Request to Issue Credential',
            object: message,
          );

          final vdipRequestIssuanceBody =
              VdipRequestIssuanceMessageBody.fromJson(
                Map<String, dynamic>.from(message.body!),
              );

          print('Issuer: No nonce found, initiating browser context switch\n');
          final email = vdipRequestIssuanceBody.credentialMeta?.data?['email'];

          if (email == null) {
            throw StateError('Issuer: Email is missing in credential meta\n');
          }

          final contextNonce = const Uuid().v4();
          final threadId = message.threadId ?? message.id;

          // Store verification request
          pendingVerifications[contextNonce] = VerificationRequest(
            nonce: contextNonce,
            threadId: threadId,
            holderDid: message.from!,
            email: email as String,
          );

          await vdipIssuer.sendSwitchContext(
            holderDid: message.from!,
            baseIssuerUrl: Uri.parse('http://localhost:8080'),
            nonce: contextNonce,
            threadId: threadId,
          );

          print(
            'Issuer: Switch context sent. Waiting for browser verification...\n',
          );

          // If we have a nonce, wait for verification result
          print('Issuer: Nonce received, waiting for verification result...\n');
        },
    onProblemReport: (message) {
      prettyPrint('Issuer: Problem occurred', object: message);
    },
  );

  // Start the flow: Holder requests credential
  print('\n${'=' * 80}');
  print('STARTING BROWSER CONTEXT SWITCH FLOW');
  print('=' * 80 + '\n');

  print('Holder: Initiating credential request...\n');

  await vdipHolder.requestCredential(
    issuerDid: issuerSigner.did,
    options: RequestCredentialsOptions(
      proposalId: 'proposal_browser_verification',
      credentialMeta: CredentialMeta(data: {'email': 'holder@example.com'}),
    ),
  );

  await ConnectionPool.instance.startConnections();
}

/// Starts the Issuer Server that handles verification callbacks
Future<HttpServer> startIssuerServer({
  required VdipIssuer vdipIssuer,
  required DidSigner issuerSigner,
  required String callbackSecret,
}) async {
  final server = await HttpServer.bind('localhost', 8080);

  server.listen((HttpRequest request) async {
    // Enable CORS for the verification page, the only browser caller. This
    // only limits which pages can read responses. It does not stop another
    // site from sending a form POST to /verification-callback, which is a
    // simple request; the token check in that handler is what protects it.
    request.response.headers.add(
      'Access-Control-Allow-Origin',
      'http://localhost:8081',
    );
    request.response.headers.add(
      'Access-Control-Allow-Methods',
      'GET, POST, OPTIONS',
    );
    request.response.headers.add(
      'Access-Control-Allow-Headers',
      'Content-Type',
    );

    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
      return;
    }

    final uri = request.uri;

    // Handle VDIP issuance endpoint - redirects to verification server
    if (uri.path == '/vdip/issuance' &&
        uri.queryParameters.containsKey('token')) {
      print(
        'Issuer Server: Received browser request, redirecting to verification...\n',
      );

      final token = uri.queryParameters['token']!;

      // Redirect to verification server with the token
      final redirectUrl = 'http://localhost:8081/verify?token=$token';

      request.response.statusCode = HttpStatus.movedTemporarily;
      request.response.headers.add('Location', redirectUrl);
      await request.response.close();
      return;
    }

    // Handle verification callback from the verification server
    if (uri.path == '/verification-callback' && request.method == 'POST') {
      // The result must come from the Verification Server, not from the
      // browser or any other caller.
      if (!isFromVerificationServer(
        request.headers[callbackSecretHeader],
        callbackSecret,
      )) {
        request.response.statusCode = HttpStatus.unauthorized;
        request.response.write('Unauthorized');
        await request.response.close();
        return;
      }

      final body = await request
          .cast<List<int>>()
          .transform(const Utf8Decoder())
          .join();
      final data = Uri.splitQueryString(body);

      final token = data['token'];
      final verified = data['verified'] == 'true';

      print('Issuer Server: Verification callback received');
      print('   - Token: ${token?.substring(0, 20)}...');
      print('   - Verified: $verified\n');

      if (token == null) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('Missing token');
        await request.response.close();
        return;
      }

      // First, decode the token to extract the nonce
      final decodedToken = JwtHelper.decode(serializedJwt: token);
      final nonce = decodedToken.claims['nonce'] as String?;

      if (nonce == null) {
        print('Issuer: No nonce found in token');
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('Invalid token: missing nonce');
        await request.response.close();
        return;
      }

      // Get the verification request for this nonce
      final verificationRequest = pendingVerifications[nonce];
      if (verificationRequest == null) {
        print('Issuer: No pending verification found for nonce: $nonce');
        request.response.statusCode = HttpStatus.unauthorized;
        request.response.write('Invalid or expired token');
        await request.response.close();
        return;
      }

      // Now validate the token with the expected values
      final validationResult = await vdipIssuer.validateHolderToken(
        token: token,
        holderDid: verificationRequest.holderDid,
        expectedNonce: verificationRequest.nonce,
        expectedThreadId: verificationRequest.threadId,
      );

      if (!validationResult.isValid) {
        print('Issuer: Token validation failed');
        print('   - Signature valid: ${validationResult.isSignatureValid}');
        print('   - Iss valid: ${validationResult.isIssuerValid}');
        print('   - Sub valid: ${validationResult.isSubjectValid}');
        print('   - Nonce valid: ${validationResult.isNonceValid}');
        print('   - Thread ID valid: ${validationResult.isThreadIdValid}');
        print('   - Expiration valid: ${validationResult.isExpirationValid}');
        if (validationResult.error != null) {
          print('   - Error: ${validationResult.error}');
        }

        request.response.statusCode = HttpStatus.unauthorized;
        request.response.write('Invalid or expired token');
        await request.response.close();
        return;
      }

      print('Issuer: Token validated successfully!');
      print('   - Nonce from token: ${validationResult.nonce}\n');

      // Use each verification once. Take it out of the store before issuing,
      // with no await in between, so a repeated callback cannot issue twice.
      if (takePendingVerification(nonce) == null) {
        print('Issuer: Verification already used for nonce: $nonce');
        request.response.statusCode = HttpStatus.conflict;
        request.response.write('Verification already used');
        await request.response.close();
        return;
      }

      if (verified) {
        print('Issuer: Verification successful! Issuing credential...\n');
        // Issue the credential
        final unsignedCredential = VcDataModelV2(
          context: JsonLdContext.fromJson([
            dmV2ContextUrl,
            'https://d2oeuqaac90cm.cloudfront.net/TTestMusicSubscriptionV1R0.jsonld',
          ]),
          credentialSchema: [
            CredentialSchema(
              id: Uri.parse(
                'https://d2oeuqaac90cm.cloudfront.net/TTestMusicSubscriptionV1R0.json',
              ),
              type: 'JsonSchemaValidator2018',
            ),
          ],
          id: Uri.parse(const Uuid().v4()),
          issuer: Issuer.uri(issuerSigner.did),
          type: {'VerifiableCredential', 'TestMusicSubscription'},
          credentialSubject: [
            CredentialSubject.fromJson({
              'id': verificationRequest.holderDid,
              'email': verificationRequest.email,
              'subscriptionType': 'premium',
              'verified': true,
              'verificationMethod': 'browser_context_switch',
            }),
          ],
        );

        final suite = LdVcDm2Suite();
        final issuedCredential = await suite.issue(
          unsignedData: unsignedCredential,
          proofGenerator: DataIntegrityEcdsaJcsGenerator(signer: issuerSigner),
        );

        await vdipIssuer.sendIssuedCredentials(
          holderDid: verificationRequest.holderDid,
          verifiableCredential: issuedCredential,
        );

        print('Issuer: Credential sent to holder!\n');
      } else {
        print('Issuer: Verification denied by user\n');
      }

      request.response.statusCode = HttpStatus.ok;
      request.response.write('OK');
      await request.response.close();
      return;
    }

    // 404 for other paths
    request.response.statusCode = HttpStatus.notFound;
    request.response.write('Not Found');
    await request.response.close();
  });

  return server;
}

/// Starts the Verification Server that displays the verification UI
Future<HttpServer> startVerificationServer({
  required String callbackSecret,
}) async {
  final server = await HttpServer.bind('localhost', 8081);

  server.listen((HttpRequest request) async {
    final uri = request.uri;

    // The verification page posts the user's decision here. The
    // Verification Server, not the browser, reports it to the Issuer Server.
    // A real verification service decides from its own checks.
    if (uri.path == '/decision' && request.method == 'POST') {
      final body = await request
          .cast<List<int>>()
          .transform(const Utf8Decoder())
          .join();
      final data = Uri.splitQueryString(body);
      final token = data['token'];

      if (token == null) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write('Missing token');
        await request.response.close();
        return;
      }

      request.response.statusCode = await _reportDecisionToIssuer(
        token: token,
        approved: data['verified'] == 'true',
        callbackSecret: callbackSecret,
      );
      await request.response.close();
      return;
    }

    // Serve the verification page
    if (uri.path == '/verify' && uri.queryParameters.containsKey('token')) {
      final token = uri.queryParameters['token']!;

      print('Verification Server: Serving verification page\n');
      print('=' * 80);
      print('BROWSER VERIFICATION PAGE');
      print('   Waiting for user to click Approve or Deny button...');
      print('=' * 80 + '\n');

      request.response.headers.contentType = ContentType.html;
      request.response.write(await _getVerificationHtml(token));
      await request.response.close();
      return;
    }

    // 404 for other paths
    request.response.statusCode = HttpStatus.notFound;
    request.response.write('Not Found');
    await request.response.close();
  });

  return server;
}

/// Reports the user's decision to the Issuer Server with the shared secret,
/// and returns the Issuer Server's status code.
Future<int> _reportDecisionToIssuer({
  required String token,
  required bool approved,
  required String callbackSecret,
}) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(
      Uri.parse('http://localhost:8080/verification-callback'),
    );
    request.headers.set(callbackSecretHeader, callbackSecret);
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.write(
      Uri(queryParameters: {'token': token, 'verified': '$approved'}).query,
    );
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close();
  }
}

/// Extracts nonce from JWT token using JwtHelper
String _extractNonceFromToken(String token) {
  try {
    final decodedToken = JwtHelper.decode(serializedJwt: token);

    return decodedToken.claims['nonce'] as String? ?? '';
  } catch (e) {
    print('Error extracting nonce: $e');
    return '';
  }
}

/// Returns the HTML for the verification page
Future<String> _getVerificationHtml(String token) async {
  final nonce = _extractNonceFromToken(token);

  // Read HTML template from file
  final htmlFile = File('example/verification_page.html');
  final htmlTemplate = await htmlFile.readAsString();

  // Replace placeholders with actual values. The nonce comes from a token
  // nobody has verified yet, so escape it.
  return htmlTemplate.replaceAll(
    '{{NONCE}}',
    const HtmlEscape().convert(nonce),
  );
}
