package com.jongseowon.frameeditor.model

import java.util.UUID

data class EditClip(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val fileName: String,
    val start: Double = 0.0,
    val end: Double,
    val speed: Double = 1.0,
    val sourceDuration: Double,
) {
    val duration: Double get() = (end - start).coerceAtLeast(0.0) / speed.coerceIn(0.25, 2.0)
}

data class TextOverlay(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val text: String,
    val x: Float = 0.5f,
    val y: Float = 0.5f,
    val color: Long = 0xFFFFFFFF,
    val fontSize: Float = 24f,
    val start: Double = 0.0,
    val end: Double = 3.0,
    val style: String = "default",
    val font: String = "system",
    val alignment: String = "center",
    val animationIn: String = "none",
    val animationOut: String = "none",
    val animationLoop: String = "none",
)

data class EditProject(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val schemaVersion: Int = 1,
    val name: String = "새 프로젝트",
    val createdAt: String,
    val modifiedAt: String = createdAt,
    val clips: List<EditClip>,
    val overlays: List<TextOverlay> = emptyList(),
) {
    val duration: Double get() = clips.sumOf(EditClip::duration)
}
