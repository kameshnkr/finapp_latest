import 'package:shared_preferences/shared_preferences.dart';

class SessionStore {
  static const _kToken = 'session_token';
  static const _kShowWelcome = 'show_welcome';
  static const _kSeenUpload = 'seen_upload';
  static const _kUserId = 'user_id';

  Future<String?> loadToken() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_kToken);
  }

  Future<void> saveToken(String token) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kToken, token);
  }

  Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kToken);
    await p.remove(_kShowWelcome);
    await p.remove(_kUserId);
  }

  Future<String?> loadUserId() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_kUserId);
  }

  Future<void> saveUserId(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kUserId, id);
  }

  /// The last statement upload whose result the user has seen.
  Future<String?> loadSeenUpload() async {
    final p = await SharedPreferences.getInstance();
    return p.getString(_kSeenUpload);
  }

  Future<void> saveSeenUpload(String jobId) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kSeenUpload, jobId);
  }

  Future<bool> loadShowWelcome() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_kShowWelcome) ?? false;
  }

  Future<void> saveShowWelcome(bool show) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kShowWelcome, show);
  }
}
