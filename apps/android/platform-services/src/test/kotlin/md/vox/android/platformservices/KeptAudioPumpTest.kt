package md.vox.android.platformservices

import java.io.File
import java.nio.file.Files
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
        override fun start() { events += "start"; if (failStart) error("start") }
        override fun read(buffer: ByteArray): Int {
            if (failRead) error("read")
            if (reads.isEmpty()) return 0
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

    @Test fun finishesNormallyAtEndOfStream() {
        val source = FakeSource(mutableListOf(100, 200))
        val sink = FakeSink()
        assertTrue(KeptAudioPump(setup(source, sink)).run())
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
        assertFalse(KeptAudioPump(setup(FakeSource(mutableListOf(5)), FakeSink(failFinish = true))).run())
    }

    @Test fun aSilentKeptFileIsDiscardedSoTheWavIsUsed() {
        val sink = FakeSink()
        assertFalse(KeptAudioPump(setup(FakeSource(mutableListOf(100, 100), silent = true), sink)).run())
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
}
