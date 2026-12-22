class UserProfile {
  const UserProfile({
    required this.id,
    required this.roleId,
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.accountStatus,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final profile = UserProfile(
      id: _readPositiveInt(json['id'], 'id'),
      roleId: _readPositiveInt(json['role_id'], 'role_id'),
      firstName: _readString(json['first_name'], maxLength: 100),
      lastName: _readString(json['last_name'], maxLength: 100),
      email: _readString(json['email'], maxLength: 254),
      accountStatus: _readString(json['account_status'], maxLength: 30),
    );

    if (profile.email.isEmpty || profile.accountStatus.isEmpty) {
      throw const FormatException('The user profile is incomplete.');
    }
    return profile;
  }

  final int id;
  final int roleId;
  final String firstName;
  final String lastName;
  final String email;
  final String accountStatus;

  String get displayName {
    final name = '$firstName $lastName'.trim();
    return name.isEmpty ? email : name;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'role_id': roleId,
    'first_name': firstName,
    'last_name': lastName,
    'email': email,
    'account_status': accountStatus,
  };

  static int _readPositiveInt(Object? value, String fieldName) {
    final parsed = switch (value) {
      final int number => number,
      final String text => int.tryParse(text),
      _ => null,
    };
    if (parsed == null || parsed <= 0) {
      throw FormatException('Invalid $fieldName.');
    }
    return parsed;
  }

  static String _readString(Object? value, {required int maxLength}) {
    if (value == null) return '';
    final text = value.toString().trim();
    if (text.length > maxLength) {
      throw const FormatException('A profile field is too long.');
    }
    return text;
  }
}
