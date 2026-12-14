/// Compile-time release switches; saved preferences and awards remain intact.
const coahosName = 'coahOS';
const coahosVersion = '0.3.0';
const coahosVersionCode = 3;
// GitHub distribution only. Play builds must explicitly disable this channel.
const coahosGitHubUpdatesEnabled = bool.fromEnvironment('COAHOS_GITHUB_UPDATES', defaultValue: true);
const coahosSignerSha256 = '63a2a47679d71400127de5416b2a756112222961443af5c654efa5a1274fe221';
const coahosAwardsEnabled = bool.fromEnvironment('COAHOS_AWARDS_ENABLED', defaultValue: false);
const coahosIconVariantsEnabled = false;
