import 'dart:math';

/// Build-time settings. Override with `--dart-define=NAME=value`.
class SalesbotConfig {
  static const siteRoot = String.fromEnvironment(
    'SITEROOT',
    defaultValue: bool.fromEnvironment('dart.vm.product')
        ? 'https://eme.world'
        : 'http://localhost:8080',
  );

  static const mediaDb = String.fromEnvironment(
    'MEDIADB',
    defaultValue: '$siteRoot/site/mediadb',
  );

  /// Endpoint under `services/` that opens the bot's chat channel. Fixed;
  /// only [siteRoot] changes between deployments.
  static const connectEndpoint = 'chat/connectmyeme.json';

  /// Scenario the agent starts the conversation in.
  static const scenario = 'my_eme_welcome_menu';

  /// Name shown in the chat header.
  static const botName = String.fromEnvironment(
    'BOT_NAME',
    defaultValue: 'EME Sales',
  );

  /// Id the visitor chats as. There is no login, so a random guest id is
  /// made once per app run unless `GUEST_ID` pins one.
  static final String guestId = const String.fromEnvironment('GUEST_ID').isNotEmpty
      ? const String.fromEnvironment('GUEST_ID')
      : 'guest-${Random().nextInt(1 << 32).toRadixString(36)}';
}
