package md.vox.android.platformservices

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The kept-audio fallbacks: none may throw into, or otherwise affect, the 16 kHz transcription path. */
class KeptAudioPumpTest {
    private class FakeSource(
        private val reads: MutableList<Int> = mutableListOf(),
        private val failStart: Boolean = false,
        private val failRead: Boolean = false,
        private val silent: Boolean = false,
    ) : KeptAudioSource {
        val events = mutableListOf<String>()
        /** Called when [reads] runs out; tests stop the pump here, as the recorder does when a recording ends. */
        var onDry: () -> Unit = {}
        override fun start() { events += "start"; if (failStart) error("start") }
        override fun read(buffer: ByteArray): Int {
            if (failRead) error("read")
            if (reads.isEmpty()) { onDry(); return 0 }
            val n = reads.removeAt(0)
            if (!silent) buffer.fill(1, 0, n)
            return n
        }
        override fun stop() { events += "stop" }
        override fun release() { events += "release" }
    }

    private class FakeSink(private val failWrite: Boolean = false, private val failFinish: Boolean = false) : KeptAudioSink {
        val events = mutableListOf<String>()
        override fun write(pcm: ByteArray, count: Int) { events += "write$count"; if (failWrite) error("write") }
        override fun finish() { events += "finish"; if (failFinish) error("finish") }
        override fun abort() { events += "abort" }
    }

    private fun setup(source: KeptAudioSource, sink: KeptAudioSink, channels: Int = 1) = KeptAudioSetup(source, sink, channels)

    /** A pump whose recording is stopped once [source] has delivered all its reads. */
    private fun recordedToTheEnd(source: FakeSource, sink: KeptAudioSink) =
        KeptAudioPump(setup(source, sink)).also { pump -> source.onDry = pump::stop }

    @Test fun finishesNormallyWhenTheRecordingStops() {
        val source = FakeSource(mutableListOf(100, 200))
        val sink = FakeSink()
        assertTrue(recordedToTheEnd(source, sink).run())
        assertEquals(listOf("write100", "write200", "finish"), sink.events)
        assertEquals(listOf("stop", "release"), source.events)
    }

    @Test fun recorderThatFailsToStartMeansNoKeptAudioAndIsReleased() {
        val source = FakeSource(failStart = true)
        assertNull(openKeptAudio(1, openSource = { source }, openSink = { FakeSink() }))
        // Tried twice; the source is released after each failed start.
        assertEquals(listOf("start", "release", "start", "release"), source.events)
    }

    @Test fun aMicrophoneThatFailsToStartOnceIsRetried() {
        val failing = FakeSource(failStart = true)
        val working = FakeSource(mutableListOf(100))
        val sources = ArrayDeque(listOf<KeptAudioSource>(failing, working))
        var waits = 0
        val result = openKeptAudio(1, openSource = { sources.removeFirst() }, openSink = { FakeSink() }, waitBeforeRetry = { waits++ })
        assertEquals(1, waits)
        assertEquals(listOf("start", "release"), failing.events)
        assertEquals(working, result?.source)
    }

    @Test fun stereoThatFailsToStartFallsBackToMonoWithoutWaiting() {
        var waits = 0
        val result = openKeptAudio(
            2,
            openSource = { channels -> FakeSource(failStart = channels == 2) },
            openSink = { FakeSink() },
            waitBeforeRetry = { waits++ },
        )
        assertEquals(1, result?.channelCount)
        assertEquals(0, waits)
    }

    @Test fun microphoneStartsBeforeTheEncoderIsCreated() {
        val order = mutableListOf<String>()
        val source = object : KeptAudioSource {
            override fun start() { order += "start" }
            override fun read(buffer: ByteArray) = 0
            override fun stop() {}
            override fun release() {}
        }
        openKeptAudio(1, openSource = { source }, openSink = { order += "encoder"; FakeSink() })
        assertEquals(listOf("start", "encoder"), order)
    }

    @Test fun encoderWriteFailureAbortsWithoutThrowing() {
        val source = FakeSource(mutableListOf(10, 10))
        val sink = FakeSink(failWrite = true)
        assertFalse(KeptAudioPump(setup(source, sink)).run())
        assertEquals(listOf("write10", "abort"), sink.events)
        assertTrue(source.events.contains("release"))
    }

    @Test fun readFailureAbortsWithoutThrowing() {
        val sink = FakeSink()
        assertFalse(KeptAudioPump(setup(FakeSource(failRead = true), sink)).run())
        assertEquals(listOf("abort"), sink.events)
    }

    @Test fun finishFailureIsReportedNotThrown() {
        assertFalse(recordedToTheEnd(FakeSource(mutableListOf(5)), FakeSink(failFinish = true)).run())
    }

    @Test fun aSilentKeptFileIsDiscardedSoTheWavIsUsed() {
        val sink = FakeSink()
        assertFalse(recordedToTheEnd(FakeSource(mutableListOf(100, 100), silent = true), sink).run())
        assertEquals(listOf("write100", "write100", "finish"), sink.events)
    }

    @Test fun stopMidRecordingFinishesTheFileOnce() {
        val gate = java.util.concurrent.CountDownLatch(1)
        val sink = FakeSink()
        val source = object : KeptAudioSource {
            var released = 0
            override fun start() {}
            override fun read(buffer: ByteArray): Int { gate.countDown(); Thread.sleep(5); buffer.fill(1, 0, 50); return 50 }
            override fun stop() {}
            override fun release() { released += 1 }
        }
        val pump = KeptAudioPump(setup(source, sink))
        var result = false
        val thread = Thread { result = pump.run() }
        thread.start()
        gate.await()
        pump.stop()
        thread.join(2_000)
        assertFalse(thread.isAlive)
        assertTrue(result)
        assertEquals(1, sink.events.count { it == "finish" })
        assertEquals(1, source.released)
    }

    @Test fun pauseStopsTheMicrophoneButKeepsOneFileOpenAcrossResume() {
        val events = java.util.Collections.synchronizedList(mutableListOf<String>())
        val firstRead = java.util.concurrent.CountDownLatch(1)
        val source = object : KeptAudioSource {
            override fun start() { events += "start" }
            override fun read(buffer: ByteArray): Int { events += "read"; buffer.fill(1, 0, 10); firstRead.countDown(); Thread.sleep(2); return 10 }
            override fun stop() { events += "stop" }
            override fun release() { events += "release" }
        }
        val sink = FakeSink()
        val pump = KeptAudioPump(setup(source, sink))
        var result = false
        val thread = Thread { result = pump.run() }
        thread.start()
        firstRead.await()
        pump.pause()
        Thread.sleep(100)
        assertEquals("stop", events.last())
        pump.resume()
        Thread.sleep(100)
        pump.stop()
        thread.join(2_000)
        assertTrue(result)
        assertEquals(1, sink.events.count { it == "finish" })
        assertEquals(listOf("stop", "start"), events.filter { it != "read" }.take(2))
    }

    @Test fun sourceInitFailureMeansNoKeptAudio() {
        assertNull(openKeptAudio(1, openSource = { null }, openSink = { FakeSink() }))
        assertNull(openKeptAudio(1, openSource = { error("init") }, openSink = { FakeSink() }))
    }

    @Test fun encoderFailureFallsBackToSpeechAndReleasesTheMicrophone() {
        val source = FakeSource()
        assertNull(openKeptAudio(1, openSource = { source }, openSink = { null }))
        assertEquals(listOf("start", "stop", "release"), source.events)
        val thrown = FakeSource()
        assertNull(openKeptAudio(1, openSource = { thrown }, openSink = { error("codec") }))
        assertEquals(listOf("start", "stop", "release"), thrown.events)
    }

    @Test fun stereoFallsBackToMonoWhenTheStereoSourceCannotOpen() {
        val opened = mutableListOf<Int>()
        val result = openKeptAudio(
            2,
            openSource = { channels -> opened += channels; if (channels == 2) null else FakeSource() },
            openSink = { FakeSink() },
        )
        assertNotNull(result)
        assertEquals(1, result!!.channelCount)
        assertEquals(listOf(2, 1), opened)
    }

    /** Pins the fallback: an interrupted-and-resumed session can leave two files; the WAV is then exported. */
    @Test fun keptFileIsOnlyUsedWhenThereIsExactlyOneNonEmptySegment() {
        val dir = Files.createTempDirectory("kept").toFile()
        try {
            assertNull(KeptAudioFiles.find(dir))
            File(dir, "kept-000.m4a").writeBytes(ByteArray(4))
            assertEquals("kept-000.m4a", KeptAudioFiles.find(dir)?.name)
            File(dir, "kept-001.m4a").writeBytes(ByteArray(4))
            assertNull(KeptAudioFiles.find(dir))
        } finally { dir.deleteRecursively() }
    }

    /** A recording directory with its 16 kHz chunk; [check] runs with the kept file's final path. */
    private fun inRecording(check: (dir: File, kept: File) -> Unit) {
        val dir = Files.createTempDirectory("kept").toFile()
        val chunk = File(dir, "chunk-000000.pcm").apply { writeBytes(ByteArray(3_200) { it.toByte() }) }
        try {
            check(dir, File(dir, "kept-000.m4a"))
            assertArrayEquals("the 16 kHz recording changed", ByteArray(3_200) { it.toByte() }, chunk.readBytes())
            assertTrue(dir.listFiles().orEmpty().none { it.name.endsWith(".part") })
        } finally { dir.deleteRecursively() }
    }

    /** Writes to the unfinished file like the real encoder does. */
    private class FileSink(file: File, private val failFinish: Boolean = false) : KeptAudioSink {
        private val stream = KeptAudioFiles.partial(file).outputStream()
        override fun write(pcm: ByteArray, count: Int) = stream.write(pcm, 0, count)
        override fun finish() { stream.close(); if (failFinish) error("finish") }
        override fun abort() = stream.close()
    }

    @Test fun aCompleteKeptFileGetsItsFinalNameAndIsUsed() = inRecording { dir, kept ->
        assertTrue(KeptAudioFiles.keep(recordedToTheEnd(FakeSource(mutableListOf(100)), FileSink(kept)), kept))
        assertEquals(kept, KeptAudioFiles.find(dir))
        assertEquals(100L, kept.length())
    }

    /** Each refused or failing second capture leaves no kept file, so the export uses the untouched 16 kHz audio. */
    @Test fun everyFailedSecondCaptureDeletesTheKeptFile() {
        val failures = mapOf<String, (File) -> KeptAudioPump>(
            "read throws" to { KeptAudioPump(setup(FakeSource(failRead = true), FileSink(it))) },
            "read error at once" to { KeptAudioPump(setup(FakeSource(mutableListOf(-6)), FileSink(it))) },
            "read error midway" to { KeptAudioPump(setup(FakeSource(mutableListOf(100, 100, -6)), FileSink(it))) },
            "ends while still recording" to { KeptAudioPump(setup(FakeSource(mutableListOf(100, 100)), FileSink(it))) },
            "only silence" to { recordedToTheEnd(FakeSource(mutableListOf(100, 100), silent = true), FileSink(it)) },
            "container cannot be closed" to { recordedToTheEnd(FakeSource(mutableListOf(100)), FileSink(it, failFinish = true)) },
        )
        for ((name, pump) in failures) inRecording { dir, kept ->
            assertFalse(name, KeptAudioFiles.keep(pump(kept), kept))
            assertFalse(name, kept.exists())
            assertNull(name, KeptAudioFiles.find(dir))
        }
    }

    @Test fun aSourceThatFailsToOpenOrStartCreatesNoFile() = inRecording { dir, kept ->
        assertNull(openKeptAudio(2, openSource = { null }, openSink = { FileSink(kept) }, waitBeforeRetry = {}))
        assertNull(openKeptAudio(2, openSource = { FakeSource(failStart = true) }, openSink = { FileSink(kept) }, waitBeforeRetry = {}))
        assertNull(KeptAudioFiles.find(dir))
    }

    @Test fun aFileLeftUnfinishedByAKilledProcessIsNeverUsed() {
        val dir = Files.createTempDirectory("kept").toFile()
        try {
            File(dir, "kept-000.m4a.part").writeBytes(ByteArray(4))
            assertNull(KeptAudioFiles.find(dir))
        } finally { dir.deleteRecursively() }
    }

    @Test fun deletingTheAudioWhileTheEncoderFinishesLeavesNothing() = inRecording { dir, kept ->
        val pump = recordedToTheEnd(FakeSource(mutableListOf(100)), object : KeptAudioSink {
            private val sink = FileSink(kept)
            override fun write(pcm: ByteArray, count: Int) = sink.write(pcm, count)
            override fun finish() { sink.finish(); assertTrue(KeptAudioFiles.delete(dir)) }
            override fun abort() = sink.abort()
        })
        assertFalse(KeptAudioFiles.keep(pump, kept))
        assertNull(KeptAudioFiles.find(dir))
    }

    @Test fun flacLengthIsWrittenWithoutTouchingTheRestOfTheHeader() {
        val file = File.createTempFile("kept", ".flac")
        try {
            val header = ByteArray(60) { 0x5A }
            "fLaC".toByteArray().copyInto(header)
            byteArrayOf(0x80.toByte(), 0, 0, 34).copyInto(header, 4)
            header[21] = 0xF0.toByte()
            file.writeBytes(header)
            java.io.RandomAccessFile(file, "rw").use { assertTrue(FlacHeader.writeTotalSamples(it, 0x3_1234_5678)) }
            val expected = header.copyOf().also { byteArrayOf(0xF3.toByte(), 0x12, 0x34, 0x56, 0x78).copyInto(it, 21) }
            assertArrayEquals(expected, file.readBytes())

            val other = ByteArray(60) { 1 }
            file.writeBytes(other)
            java.io.RandomAccessFile(file, "rw").use { assertFalse(FlacHeader.writeTotalSamples(it, 480)) }
            assertArrayEquals(other, file.readBytes())
        } finally { file.delete() }
    }
}
