allprojects {
    repositories {
        google()
        mavenCentral()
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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// lintVital 在部分插件源码上会崩溃(工具自身问题),release 构建不跑 lint。
subprojects {
    tasks.matching { it.name.startsWith("lintVital") || it.name.startsWith("lintAnalyze") || it.name.startsWith("lintReport") }.configureEach { enabled = false }
}
