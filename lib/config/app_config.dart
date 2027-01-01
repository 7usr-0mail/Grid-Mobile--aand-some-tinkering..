import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Public service endpoints, shipped in code instead of a bundled `.env` file.
///
/// These are the same values the release and CI workflows wrote into `.env`
/// before. None of them is a secret: they are server URLs and the Turnstile
/// *site* key, which is public by design. Keeping them out of the asset bundle
/// means `.env` no longer ships inside the app.
const String _defaultEnv = '''
MATRIX_SERVER_URL=https://matrix.mygrid.app
GAUTH_URL=https://gauth.mygrid.app
HOMESERVER=matrix.mygrid.app
MAPS_URL=https://map.mygrid.app/v1/protomaps.pmtiles
VERSION_CHECK_URL=https://version.mygrid.app
TURNSTILE_SITE_KEY=0x4AAAAAACuoM-Fe6MODnKzk
''';

/// Fills `dotenv.env` from the values above. Safe to call more than once.
void loadAppConfig() {
  dotenv.testLoad(fileInput: _defaultEnv);
}
