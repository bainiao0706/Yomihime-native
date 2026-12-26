val embedded = providers.gradleProperty("embedded").isPresent
rootProject.name = if (embedded) "Yomihime" else System.getenv("ProductName") ?: "Suwayomi-Server"

if (!embedded) {
    include("server")
    include("server:i18n")
    include("server:server-config")
    include("server:server-config-generate")
}

include("AndroidCompat")
include("AndroidCompat:Config")
include("reader-runtime")

enableFeaturePreview("TYPESAFE_PROJECT_ACCESSORS")
