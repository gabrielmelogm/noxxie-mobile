package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TablesTest {
    private fun person(id: String, seat: TableSeat?, tables: Boolean? = true) =
        VoiceParticipant(id, NoxxieJson.decodeFromString<User>("""{"id":"$id","name":"$id"}"""), muted = false, deafened = false, tables = tables, seat = seat)

    // Os mesmos números de `apps/desktop/src/lib/tables.test.ts`: mude juntos.
    @Test fun `volume entre mesas igual ao dos outros apps`() = listOf(
        listOf(2, 1, 2) to 0.33, listOf(3, 1, 2) to 0.319, listOf(3, 1, 3) to 0.392, listOf(3, 2, 3) to 0.405,
        listOf(4, 1, 2) to 0.33, listOf(4, 1, 3) to 0.437, listOf(4, 1, 4) to 0.273,
        listOf(6, 1, 2) to 0.419, listOf(6, 1, 3) to 0.203, listOf(6, 1, 4) to 0.437, listOf(6, 1, 5) to 0.357, listOf(6, 1, 6) to 0.174,
    ).forEach { (case, volume) ->
        val (count, from, to) = case
        val tables = (1..count).toList()
        assertEquals(volume, TableMode.volume(tables, from, to), 0.005, "$case")
        assertEquals(TableMode.volume(tables, from, to), TableMode.volume(tables, to, from), 1e-9)
    }

    @Test fun `na mesma mesa todos se ouvem e app antigo fica normal`() {
        val people = listOf(person("a", TableSeat(1, 0)), person("b", TableSeat(1, 1)), person("c", TableSeat(2, 0)), person("old", TableSeat(2, 1), tables = false))
        val volumes = TableMode.volumes(people, "a")
        assertEquals(1.0, volumes["b"])
        assertEquals(1.0, volumes["old"])
        assertEquals(0.33, volumes.getValue("c"), 0.005)
        assertEquals(1.0, TableMode.volumes(people, "a", TableSeat(2, 2))["c"])
        assertEquals(mapOf("x" to 1.0), TableMode.volumes(listOf(person("x", null)), "a"))
    }

    @Test fun `as mesas vêm de quem está sentado`() {
        assertEquals(listOf(1), TableMode.tables(emptyList()))
        assertEquals(listOf(1, 2, 4), TableMode.tables(listOf(TableSeat(4, 0), null, TableSeat(2, 1))))
        assertEquals(2, TableMode.newTable(listOf(TableSeat(1, 0), TableSeat(3, 0))))
        assertNull(TableMode.newTable((2..6).map { TableSeat(it, 0) }))
    }

    @Test fun `soltar cai na cadeira livre mais perto`() {
        val layout = TableMode.Layout(listOf(1, 2), 360f)
        val chair = layout.chair(TableSeat(2, 1))!!
        assertEquals(chair.seat, layout.nearest(chair.x, chair.y, emptyList()))
        val other = layout.nearest(chair.x + 5, chair.y, listOf(chair.seat))
        assertNotEquals(chair.seat, other)
        assertEquals(2, other?.table)
    }

    @Test fun `escolhas em seguida viram uma e a última vale`() {
        val choice = SeatChoice()
        assertTrue(choice.choose(TableSeat(1, 1)))
        assertEquals(RealtimeCommand.Sit(1, 1), choice.take())
        assertTrue(choice.choose(TableSeat(1, 2)))
        assertFalse(choice.choose(TableSeat(1, 3)))
        // A resposta da primeira não desfaz a última.
        choice.answered()
        assertEquals(TableSeat(1, 3), choice.seat)
        assertEquals(RealtimeCommand.Sit(1, 3), choice.take())
        choice.answered()
        assertNull(choice.seat)
        choice.choose(TableSeat(2, 0), newTable = true)
        assertEquals(RealtimeCommand.NewTable, choice.take())
    }

    @Test fun `protocolo leva as cadeiras`() {
        val user = """{"id":"u","name":"Ana"}"""
        val joined = assertIs<RealtimeEvent.VoiceJoined>(decodeEvent("""{"type":"voice.joined","channelId":"c","peerId":"p","table":{"by":$user},"participants":[{"peerId":"p","user":$user,"muted":false,"deafened":false,"tables":true,"seat":{"table":2,"chair":4}}]}"""))
        assertEquals("Ana", joined.table?.by?.name)
        assertEquals(TableSeat(2, 4), joined.participants.single().seat)
        // Servidor antigo: sem mesa.
        assertNull(assertIs<RealtimeEvent.VoiceJoined>(decodeEvent("""{"type":"voice.joined","channelId":"c","peerId":"p","participants":[]}""")).table)
        assertEquals(TableSeat(1, 0), assertIs<RealtimeEvent.VoiceSeat>(decodeEvent("""{"type":"voice.seat","channelId":"c","peerId":"p","seat":{"table":1,"chair":0}}""")).seat)

        fun sent(command: RealtimeCommand) = NoxxieJson.encodeToString(RealtimeCommand.serializer(), command)
        assertEquals("""{"type":"voice.join","channelId":"c","muted":false,"deafened":false,"tables":true}""", sent(RealtimeCommand.JoinVoice("c", muted = false, deafened = false)))
        assertEquals("""{"type":"voice.join","channelId":"c","muted":false,"deafened":false,"resume":true,"tables":true,"seat":{"table":1,"chair":0}}""", sent(RealtimeCommand.JoinVoice("c", muted = false, deafened = false, resume = true, seat = TableSeat(1, 0))))
        assertEquals("""{"type":"voice.seat","table":1,"chair":0}""", sent(RealtimeCommand.Sit(1, 0)))
        assertEquals("""{"type":"voice.table.new"}""", sent(RealtimeCommand.NewTable))
    }
}
