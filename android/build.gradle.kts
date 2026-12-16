allprojects {
    repositories {
        google()
        mavenCentral()
        // AudioSwitch is a transitive Android dependency of flutter_webrtc.
        maven {
            url = uri("https://jitpack.io")
            content { includeModule("com.github.davidliu", "audioswitch") }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}
// Release-сборка гоняет lintVital и по коду плагинов; на image_picker_android сам lint падает
// с внутренней ошибкой (NoSuchMethodError в JavaDocParser). Чужой код мы не проверяем.
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
