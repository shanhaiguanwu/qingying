import 'dart:convert';

class AccountSession {
  final String sourceId, token;
  final Map<String, dynamic> profile;
  const AccountSession(this.sourceId, this.token, this.profile);
  factory AccountSession.fromJson(Map<String, dynamic> j) => AccountSession(
    j['sourceId'] as String,
    j['token'] as String,
    Map<String, dynamic>.from(j['profile'] ?? {}),
  );
  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'token': token,
    'profile': {
      for (final key in [
        'user_id',
        'id',
        'user_name',
        'user_nick_name',
        'user_portrait',
      ])
        if (profile.containsKey(key)) key: profile[key],
    },
  };
  String get userId => (profile['user_id'] ?? profile['id'] ?? '').toString();
  String get name =>
      (profile['user_nick_name'] ?? profile['user_name'] ?? '我的账号').toString();
  String encode() => jsonEncode(toJson());
}
