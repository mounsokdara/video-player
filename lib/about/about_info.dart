class AboutInfo {
  AboutInfo._();

  static const name = 'Video Player';
  static const author = 'Moun Sokdara';
  static const displayVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.5.1');
  static const buildNumber = String.fromEnvironment('APP_BUILD', defaultValue: '15');
  static const cpu = String.fromEnvironment('APP_CPU', defaultValue: '');
  static const displayVersionWithCpu = cpu == '' ? displayVersion : '${displayVersion}_$cpu';
  static const displayVersionWithCode =
      buildNumber == '' ? displayVersionWithCpu : '$displayVersionWithCpu ($buildNumber)';

  static const isFdroid = bool.fromEnvironment('FDROID');
  static const channelName = isFdroid ? 'F-Droid' : 'GitHub';
  static const tagline = 'Local-only Material 3 player. Your videos never leave the device.';

  static const githubLogin = 'mounsokdara';
  static const profileUrl = 'https://github.com/$githubLogin';
  static const repoSlug = '$githubLogin/video-player';
  static const repoUrl = 'https://github.com/$repoSlug';
  static const releasesUrl = '$repoUrl/releases';
  static const issuesUrl = '$repoUrl/issues';

  static const applicationId = 'com.mounsokdara.video_player';
  static String fdroidPackageUrl(String lang) {
    final code = lang.trim().isEmpty ? 'en' : lang.trim().split(RegExp(r'[_-]')).first.toLowerCase();
    return 'https://f-droid.org/$code/packages/$applicationId/';
  }

  static const authorRole = 'Lead Developer';

  static const supportUrl = 'https://github.com/sponsors/$githubLogin';

  static const contactEmail = '';
}
