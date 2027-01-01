package xyz.nulldev.androidcompat.pm

import android.content.pm.PackageInfo
import android.content.pm.Signature
import android.os.Bundle
import com.android.apksig.ApkVerifier
import com.googlecode.d2j.dex.Dex2jar
import net.dongliu.apk.parser.ApkFile
import net.dongliu.apk.parser.ApkParsers
import org.w3c.dom.Element
import org.w3c.dom.Node
import org.w3c.dom.NodeList
import java.io.File
import javax.imageio.ImageIO
import javax.xml.parsers.DocumentBuilderFactory

data class InstalledPackage(
    val root: File,
) {
    val apk = File(root, "package.apk")
    val jar = File(root, "translated.jar")
    val icon = File(root, "icon.png")

    val info: PackageInfo
        get() =
            ApkParsers.getMetaInfo(apk).toPackageInfo(apk).also {
                ApkFile(apk).use { parsed ->
                    val dbFactory =
                        DocumentBuilderFactory.newInstance().apply {
                            setFeature("http://apache.org/xml/features/disallow-doctype-decl", true)
                        }
                    val dBuilder = dbFactory.newDocumentBuilder()
                    val doc =
                        parsed.manifestXml.byteInputStream().use { stream ->
                            dBuilder.parse(stream)
                        }

                    it.applicationInfo.metaData =
                        Bundle().apply {
                            val appTag = doc.getElementsByTagName("application").item(0)

                            appTag
                                ?.childNodes
                                ?.toList()
                                ?.filter { node ->
                                    node.nodeType == Node.ELEMENT_NODE
                                }?.map { node ->
                                    node as Element
                                }?.filter { el ->
                                    el.tagName == "meta-data"
                                }?.map { el ->
                                    putString(
                                        el.attributes.getNamedItem("android:name").nodeValue,
                                        el.attributes.getNamedItem("android:value").nodeValue,
                                    )
                                }
                        }

                    it.signatures =
                        (
                            parsed.apkSingers.flatMap { signer -> signer.certificateMetas }
                            // + parsed.apkV2Singers.flatMap { it.certificateMetas }
                        ) // Blocked by: https://github.com/hsiafan/apk-parser/issues/72
                            .map { cert -> Signature(cert.data) }
                            .toTypedArray()
                }
            }

    fun verify(): Boolean {
        val res =
            ApkVerifier
                .Builder(apk)
                .build()
                .verify()

        return res.isVerified
    }

    fun writeIcon() {
        try {
            val read =
                ApkFile(apk).use { parsed ->
                    parsed.allIcons
                        .filter { it.isFile }
                        .mapNotNull { face ->
                            face.data.inputStream().use { stream ->
                                ImageIO.read(stream)
                            }
                        }.sortedByDescending { it.width * it.height }
                        .firstOrNull()
                } ?: return

            ImageIO.write(read, "png", icon)
        } catch (e: Exception) {
            icon.delete()
        }
    }

    fun writeJar() {
        try {
            Dex2jar.from(apk).to(jar.toPath())
        } catch (e: Exception) {
            jar.delete()
        }
    }

    companion object {
        fun NodeList.toList(): List<Node> {
            val out = mutableListOf<Node>()

            for (i in 0 until length) {
                out += item(i)
            }

            return out
        }
    }
}
