/// Les accès de l'application chez Google et Meta. Ces valeurs sont publiques ; aucun secret ne va dans ce dépôt.
enum PlatformAccess {
    /// Identifiant client OAuth de type iOS, créé dans Google Cloud : « 123-abc.apps.googleusercontent.com ».
    static let googleClientID = ""
    /// À activer quand le site a les secrets FACEBOOK_APP_ID et FACEBOOK_APP_SECRET.
    static let hasFacebook = false
}
