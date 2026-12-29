plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

fun propriedade(nome: String) = providers.gradleProperty(nome).get()

val raiz = rootDir.parentFile
val versaoNdk = propriedade("popcorn.ndk")
val plataforma = propriedade("popcorn.plataforma").toInt()
val abi = propriedade("popcorn.abi")
val minimo = 26
// Uma pasta por ABI: um APK não leva a biblioteca do outro.
val bibliotecas = layout.buildDirectory.dir("rust/$abi")

// A versão é a do Cargo.toml: 1.2.3 vira o código 10203.
val versao = raiz.resolve("Cargo.toml").readLines()
    .first { it.startsWith("version") }
    .substringAfter('"').substringBefore('"')
val codigo = versao.split('.').fold(0) { n, parte -> n * 100 + parte.toInt() }

// A parte Kotlin do verificador precisa ser da versão que o cargo travou.
val versaoDoVerificador = raiz.resolve("Cargo.lock").readLines()
    .dropWhile { it != "name = \"rustls-platform-verifier-android\"" }
    .first { it.startsWith("version = ") }
    .substringAfter('"').substringBefore('"')

android {
    namespace = "io.github.antoniofernandodj.popcorntimers"
    compileSdk = plataforma
    buildToolsVersion = propriedade("popcorn.buildTools")
    ndkVersion = versaoNdk

    defaultConfig {
        // Mudar o id depois cria outro app, sem os dados deste.
        applicationId = "io.github.antoniofernandodj.popcorntimers"
        minSdk = minimo
        // A partir do 35 há a exigência de páginas de 16 KB.
        targetSdk = 34
        versionCode = codigo
        versionName = versao
        ndk { abiFilters += abi }
        manifestPlaceholders["configChanges"] = listOf(
            "orientation",
            "screenSize",
            "smallestScreenSize",
            "screenLayout",
            "keyboardHidden",
            "density",
            "uiMode",
            "colorMode",
            "fontScale",
            "fontWeightAdjustment",
            "grammaticalGender",
            "keyboard",
            "layoutDirection",
            "locale",
            "mcc",
            "mnc",
            "navigation",
            "touchscreen",
        ).joinToString("|")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }

    sourceSets["main"].jniLibs.srcDir(bibliotecas)
}

dependencies {
    implementation(
        "org.rustls:rustls-platform-verifier:$versaoDoVerificador",
    )
}

// Sempre em release: em debug a biblioteca fica enorme e a tela, lenta. Roda a
// cada build, porque só o cargo sabe se algo mudou.
val compilarRust by tasks.registering(Exec::class) {
    workingDir = raiz
    environment(
        "ANDROID_NDK_HOME",
        android.sdkDirectory.resolve("ndk/$versaoNdk").path,
    )
    commandLine(
        "cargo", "ndk",
        "--target", abi,
        "--platform", "$minimo",
        // O Luau é C++: sem a `libc++_shared.so` no APK, o app não abre.
        "--link-libcxx-shared",
        "--output-dir", bibliotecas.get().asFile.path,
        "build", "--locked", "--release", "--lib",
    )
}

tasks.named("preBuild") { dependsOn(compilarRust) }
