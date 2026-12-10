// VisionClaude for Android (#49): the same channel protocol as the iPhone app.
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        // Meta's Wearables Device Access Toolkit is on Maven Central: no token needed.
        mavenCentral()
    }
}

rootProject.name = "VisionClaude"
include(":app")
