final _inviteCode = RegExp(r'^[A-Za-z0-9_-]{43}$');

String? invitationCode(String input) {
  final value = input.trim();
  if (_inviteCode.hasMatch(value)) return value;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.userInfo.isNotEmpty || uri.hasQuery) return null;
  final code = switch (uri) {
    Uri(scheme: 'https', path: '/invite', :final host, :final fragment)
        when host.isNotEmpty =>
      fragment,
    Uri(
      scheme: 'kagaz',
      host: 'invite',
      hasFragment: false,
      :final pathSegments,
    )
        when !uri.hasPort && pathSegments.length == 1 =>
      pathSegments.single,
    _ => '',
  };
  return _inviteCode.hasMatch(code) ? code : null;
}
