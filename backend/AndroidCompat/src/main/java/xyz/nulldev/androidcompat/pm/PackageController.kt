package xyz.nulldev.androidcompat.pm

import net.dongliu.apk.parser.ApkParsers
import org.koin.mp.KoinPlatformTools
import xyz.nulldev.androidcompat.io.AndroidFiles
import java.io.File
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.CopyOnWriteArrayList

class PackageController {
    companion object {
        private val PACKAGE_NAME_REGEX =
            Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$")
    }

    private val androidFiles: AndroidFiles by KoinPlatformTools.defaultContext().get().inject()
    private val uninstallListeners = CopyOnWriteArrayList<(String) -> Unit>()

    fun registerUninstallListener(listener: (String) -> Unit) {
        uninstallListeners.add(listener)
    }

    fun unregisterUninstallListener(listener: (String) -> Unit) {
        uninstallListeners.remove(listener)
    }

    private fun resolvePackageDir(packageName: String): File {
        require(PACKAGE_NAME_REGEX.matches(packageName)) {
            "Invalid package name: $packageName"
        }
        val baseDir = androidFiles.packagesDir.canonicalFile
        val rawTarget = File(baseDir, packageName)
        require(!Files.isSymbolicLink(rawTarget.toPath())) {
            "Refusing to follow symbolic link for package: $packageName"
        }
        val target = rawTarget.canonicalFile
        val basePath = baseDir.toPath()
        val targetPath = target.toPath()
        require(targetPath.startsWith(basePath) && targetPath != basePath) {
            "Package directory escapes packagesDir: $packageName"
        }
        return target
    }

    private fun findRoot(apk: File): File {
        val pn = ApkParsers.getMetaInfo(apk).packageName

        return resolvePackageDir(pn)
    }

    private fun moveDir(src: File, dst: File) {
        try {
            Files.move(src.toPath(), dst.toPath(), StandardCopyOption.ATOMIC_MOVE)
        } catch (_: AtomicMoveNotSupportedException) {
            Files.move(src.toPath(), dst.toPath())
        }
    }

    fun installPackage(
        apk: File,
        allowReinstall: Boolean,
    ) {
        val root = findRoot(apk)
        val existed = root.exists()
        if (existed && !allowReinstall) {
            throw IllegalStateException("Package already installed!")
        }

        val baseDir = androidFiles.packagesDir.canonicalFile
        baseDir.mkdirs()
        val stagingDir = Files.createTempDirectory(baseDir.toPath(), ".install-${root.name}-").toFile()
        var backupDir: File? = null
        try {
            val staged = InstalledPackage(stagingDir)
            apk.copyTo(staged.apk)
            staged.writeIcon()
            staged.writeJar()

            if (!staged.jar.exists()) {
                throw IllegalStateException("Failed to translate APK dex!")
            }

            if (root.exists()) {
                if (!allowReinstall) {
                    throw IllegalStateException("Package already installed!")
                }
                val backup = Files.createTempDirectory(baseDir.toPath(), ".backup-${root.name}-").toFile()
                backup.delete()
                moveDir(root, backup)
                backupDir = backup
            }

            moveDir(stagingDir, root)
            backupDir?.let { runCatching { it.deleteRecursively() } }
            backupDir = null
        } catch (t: Throwable) {
            runCatching { stagingDir.deleteRecursively() }
            if (backupDir != null && backupDir.exists() && !root.exists()) {
                runCatching { moveDir(backupDir, root) }
            }
            throw t
        }
    }

    fun listInstalled(): List<InstalledPackage> =
        androidFiles.packagesDir
            .listFiles()
            .orEmpty()
            .filter {
                it.isDirectory && !it.name.startsWith(".") && !Files.isSymbolicLink(it.toPath())
            }.map {
                InstalledPackage(it)
            }

    fun deletePackage(pack: InstalledPackage) {
        if (!pack.root.exists()) error("Package was never installed!")
        require(!Files.isSymbolicLink(pack.root.toPath())) {
            "Refusing to delete symbolic link: ${pack.root}"
        }

        val basePath = androidFiles.packagesDir.canonicalFile.toPath()
        val rootPath = pack.root.canonicalFile.toPath()
        require(rootPath.startsWith(basePath) && rootPath != basePath) {
            "Refusing to delete directory outside packagesDir"
        }

        val packageName = pack.info.packageName
        pack.root.deleteRecursively()
        uninstallListeners.forEach {
            it(packageName)
        }
    }

    fun findPackage(packageName: String): InstalledPackage? {
        val file = resolvePackageDir(packageName)
        return if (file.exists()) {
            InstalledPackage(file)
        } else {
            null
        }
    }

    fun findJarFromApk(apkFile: File): File? {
        val pkgName = ApkParsers.getMetaInfo(apkFile).packageName
        return findPackage(pkgName)?.jar
    }
}
