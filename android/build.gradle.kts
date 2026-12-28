plugins {
    id("com.android.library") version "9.5.3"
    `maven-publish`
}

group = "io.github.akshaynexus"
version = "0.3.0"

android {
    namespace = "io.github.akshaynexus.sonyhtcontrol"
    // Preserve support for consumers compiling with API 36.
    compileSdk = 36
    defaultConfig { minSdk = 23 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    publishing {
        singleVariant("release") { withSourcesJar() }
    }
}

dependencies {
    api("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.11.0")
    // Newer OkHttp Android artifacts require the consuming app to compile against API 37.
    implementation("com.squareup.okhttp3:okhttp:5.3.2")
    testImplementation("junit:junit:4.13.2")
    testImplementation("com.squareup.okhttp3:mockwebserver:5.3.2")
    testImplementation("org.json:json:20261213")
}

publishing {
    publications {
        register<MavenPublication>("release") {
            pom {
                licenses {
                    license {
                        name.set("MIT License")
                        url.set("https://opensource.org/license/mit")
                        distribution.set("repo")
                    }
                }
            }
            afterEvaluate { from(components["release"]) }
        }
    }
    repositories {
        maven { name = "build"; url = uri(layout.buildDirectory.dir("repo")) }
    }
}
