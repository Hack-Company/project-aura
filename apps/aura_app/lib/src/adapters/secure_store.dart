import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The one secure store used by the app.
///
/// On macOS the data-protection keychain needs a keychain-access-groups
/// entitlement tied to a paid Apple team; ad-hoc and free-account builds
/// get error -34018. The login keychain works in the sandbox without it.
const secureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);
