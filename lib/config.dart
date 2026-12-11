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
  static const connectEndpoint = 'chat/connectpublic.json';

  /// Where forms the agent sends are posted back. The connect endpoint,
  /// because `chat/changescenario.json` requires a login.
  static const formPath = '/services/$connectEndpoint';

  /// Messages of a public channel, `services/` relative.
  static const historyEndpoint = 'chat/publichistory.json';

  static var channelType =
      'agentonboarding'; // overridden by connectpublic.xconf
  /// Scenario the agent starts the conversation in.
  static const scenario = 'eme_chatbot_visitor_chat';
  static const functionName = 'eme_chatbot_visitor_chat_confirm';

  /// Name shown in the chat header.
  static const botName = String.fromEnvironment(
    'BOT_NAME',
    defaultValue: 'EME Sales',
  );

  /// Id of the sales emeprofile that answers (`?profile=`). Empty means the
  /// server's default.
  static final profile = Uri.base.queryParameters['profile'] ?? '';

  /// Origin of the page that embeds the chat (`?embed=`, set by
  /// `web/embed.js`). Empty when the app is opened on its own.
  static final embedOrigin = Uri.base.queryParameters['embed'] ?? '';

  /// Everyone chats as the shared `anonymous` user; there is no login. The
  /// server keeps visitors apart by channel, not by user.
  static const userId = 'anonymous';
}
