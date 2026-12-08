/// Firebase configuration for SOLAR PLANNER PRO.
/// Connects directly to the same provisioned Firebase project & named
/// Enterprise Firestore database as SOLAR PLANNER across Android, iOS,
/// Windows, macOS, Linux, and Web without native C++/Gradle build blockers.
class FirebaseAppConfig {
  static const String appName = 'SOLAR PLANNER PRO';
  static const String projectId = 'gen-lang-client-0081644580';
  static const String appId = '1:492771890616:web:d020f97f20d8d4a7016b4d';
  static const String apiKey = 'AIzaSyAg7B5tI45TX9y-86a5aJ_CTCSbzVRGXJ4';
  static const String authDomain = 'gen-lang-client-0081644580.firebaseapp.com';
  static const String firestoreDatabaseId =
      'ai-studio-solarplant-474531b1-5b82-4e28-ba32-abbcb4263731';
  static const String storageBucket = 'gen-lang-client-0081644580.firebasestorage.app';
  static const String messagingSenderId = '492771890616';
  static const String adminEmail = 'veera.official1997@gmail.com';

  static String get firestoreDocumentsPathPrefix =>
      'projects/$projectId/databases/$firestoreDatabaseId/documents';

  static String get firestoreDocumentsBase =>
      'https://firestore.googleapis.com/v1/$firestoreDocumentsPathPrefix';

  static String documentName(String collection, String docId) =>
      '$firestoreDocumentsPathPrefix/$collection/$docId';

  static Uri documentUri(String docPath, {Map<String, String>? extraQuery}) {
    final clean = docPath.startsWith('/') ? docPath.substring(1) : docPath;
    final qp = <String, String>{'key': apiKey};
    if (extraQuery != null) qp.addAll(extraQuery);
    return Uri.parse('$firestoreDocumentsBase/$clean').replace(queryParameters: qp);
  }

  static Uri documentsCommitUri() =>
      Uri.parse('$firestoreDocumentsBase:commit').replace(queryParameters: {'key': apiKey});

  static Uri runQueryUri() =>
      Uri.parse('$firestoreDocumentsBase:runQuery').replace(queryParameters: {'key': apiKey});

  static Uri signInWithPasswordUri() => Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$apiKey');

  static Uri signUpUri() => Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=$apiKey');

  static Uri accountsLookupUri() => Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=$apiKey');

  static Uri sendOobCodeUri() => Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=$apiKey');

  static Uri refreshTokenUri() =>
      Uri.parse('https://securetoken.googleapis.com/v1/token?key=$apiKey');
}
