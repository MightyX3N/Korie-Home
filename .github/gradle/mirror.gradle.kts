// Release builds only: Maven Central answers "429 Too Many Requests" to GitHub's build machines at
// times, and Gradle then stalls retrying. Google's mirror of Maven Central is asked first; Central
// itself stays as the fallback for anything the mirror doesn't have yet.
fun RepositoryHandler.useMirror() {
    if (findByName("CentralMirror") != null) return
    val mirror = maven("https://maven-central.storage-download.googleapis.com/maven2/") { name = "CentralMirror" }
    remove(mirror)
    addFirst(mirror)
}
// Each build's settings, the Flutter Gradle plugin's own build included.
gradle.settingsEvaluated {
    // An empty list means "the Plugin Portal" to Gradle: keep it when adding the mirror.
    if (pluginManagement.repositories.isEmpty()) pluginManagement.repositories.gradlePluginPortal()
    pluginManagement.repositories.useMirror()
    dependencyResolutionManagement.repositories.useMirror()
}
// Projects (Flutter plugins) and their buildscript blocks list Central themselves; adding a
// repository there isn't allowed with this project's settings, so Central's address is pointed
// at the mirror instead.
fun RepositoryHandler.centralToMirror() = withType(MavenArtifactRepository::class.java).configureEach {
    if (url.host == "repo.maven.apache.org" || url.host == "repo1.maven.org") setUrl("https://maven-central.storage-download.googleapis.com/maven2/")
}
allprojects {
    buildscript.repositories.centralToMirror()
    repositories.centralToMirror()
}
