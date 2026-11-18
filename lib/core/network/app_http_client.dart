import 'package:http/http.dart' as http;

import 'app_http_client_web.dart'
    if (dart.library.io) 'app_http_client_io.dart'
    as platform;

/// Creates a platform HTTP client owned by its caller.
///
/// The platform implementation keeps browser requests on the browser client
/// and lets native clients honor the host system's proxy configuration.
http.Client createAppHttpClient() => platform.createAppHttpClient();
