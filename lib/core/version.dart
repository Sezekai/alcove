/// This copy of Alcove's version (set when it's built with
/// --dart-define=ALCOVE_VERSION; "dev" otherwise, which never updates itself).
const appVersion = String.fromEnvironment('ALCOVE_VERSION', defaultValue: 'dev');
