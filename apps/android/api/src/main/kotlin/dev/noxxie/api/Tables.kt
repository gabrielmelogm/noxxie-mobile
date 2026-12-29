package dev.noxxie.api

import kotlin.math.hypot
import kotlinx.serialization.Serializable

/** Uma cadeira numa sala em modo mesa: mesa de 1 a 6, cadeira de 0 a 5. */
@Serializable
data class TableSeat(val table: Int, val chair: Int)

/** Uma sala em modo mesa. [by]: quem ligou, ou null se a conta não existe mais. */
@Serializable
data class TableRoom(val by: User? = null)

/**
 * O modo mesa: quem ouve quem, e a que volume. As regras e os números dos testes são os de
 * `apps/desktop/src/lib/tables.ts`, para duas pessoas sempre concordarem na distância entre elas.
 */
object TableMode {
    const val MAX_TABLES = 6
    const val CHAIRS = 6
    /** As outras mesas nunca ficam mais baixas que isto. */
    const val MIN_VOLUME = 0.15

    /** Onde cada mesa fica no salão do desktop (0 a 1), pela quantidade. */
    private val halls = listOf(
        listOf(0.5 to 0.45),
        listOf(0.27 to 0.45, 0.73 to 0.45),
        listOf(0.25 to 0.3, 0.72 to 0.3, 0.5 to 0.74),
        listOf(0.27 to 0.28, 0.73 to 0.28, 0.27 to 0.74, 0.73 to 0.74),
        listOf(0.18 to 0.28, 0.5 to 0.28, 0.82 to 0.28, 0.18 to 0.74, 0.5 to 0.74, 0.82 to 0.74),
    )

    /** As mesas da sala, por número: a primeira e as que têm alguém. */
    fun tables(seats: List<TableSeat?>): List<Int> = (seats.mapNotNull { it?.table } + 1).distinct().sorted()

    /** O número de uma mesa nova (o servidor decide igual), ou null no limite. */
    fun newTable(others: List<TableSeat?>): Int? = tables(others).let { used -> (1..MAX_TABLES).firstOrNull { it !in used } }

    /** A que volume uma mesa chega na outra. */
    fun volume(tables: List<Int>, from: Int, to: Int): Double {
        if (from == to) return 1.0
        val places = halls[tables.size.coerceIn(1, halls.size) - 1]
        val a = places.getOrNull(tables.indexOf(from)) ?: return 1.0
        val b = places.getOrNull(tables.indexOf(to)) ?: return 1.0
        val distance = hypot(b.first - a.first, (b.second - a.second) * 0.6)
        val t = ((distance - 0.2) / 0.6).coerceIn(0.0, 1.0)
        return maxOf(MIN_VOLUME, 0.45 - 0.3 * t * t * (3 - 2 * t))
    }

    /**
     * A que volume cada pessoa chega em [me], com [seat] no lugar da cadeira atual, se vier.
     * Um app antigo não conhece o modo: é ouvido normalmente.
     */
    fun volumes(people: List<VoiceParticipant>, me: String, seat: TableSeat? = null): Map<String, Double> {
        val mine = seat ?: people.firstOrNull { it.peerId == me }?.seat
        val tables = tables(people.filter { it.peerId != me }.map { it.seat } + mine)
        return people.associate { person ->
            val theirs = person.seat
            person.peerId to
                if (person.peerId == me || mine == null || theirs == null || person.tables == false) 1.0
                else volume(tables, mine.table, theirs.table)
        }
    }

    /** Mesas uma embaixo da outra, em dp. */
    class Layout(numbers: List<Int>, width: Float) {
        class Table(val number: Int, val x: Float, val y: Float, val width: Float, val height: Float)
        /** [above]: acima da mesa, com o nome do lado de fora. */
        class Chair(val seat: TableSeat, val x: Float, val y: Float, val above: Boolean)

        val tables = numbers.mapIndexed { index, number -> Table(number, width / 2, SLOT * (index + .5f), width * .72f, 58f) }
        val chairs = tables.flatMap { table ->
            (0 until CHAIRS).map { chair ->
                val above = chair < 3
                val column = if (above) chair - 1 else 4 - chair
                Chair(TableSeat(table.number, chair), table.x + column * table.width * .36f, table.y + (if (above) -1 else 1) * (table.height / 2 + 34), above)
            }
        }
        val height = numbers.size * SLOT

        fun chair(seat: TableSeat?) = chairs.firstOrNull { it.seat == seat }

        /** A cadeira livre mais perto de um ponto ([others]: as de todas as outras pessoas). */
        fun nearest(x: Float, y: Float, others: List<TableSeat?>): TableSeat? =
            chairs.filter { it.seat !in others }.minByOrNull { hypot(it.x - x, it.y - y) }?.seat

        companion object { const val SLOT = 220f }
    }
}

/**
 * A cadeira que a pessoa escolheu, até o servidor responder. Escolhas em seguida viram uma só,
 * e a última sempre vai.
 */
class SeatChoice {
    var seat: TableSeat? = null; private set
    private var fresh = false
    private var scheduled = false
    private var unanswered = 0

    /** Escolhe. Devolve se falta agendar o envio ([take]). */
    fun choose(seat: TableSeat, newTable: Boolean = false): Boolean {
        this.seat = seat
        fresh = newTable
        return !scheduled.also { scheduled = true }
    }

    /** O comando da última escolha. */
    fun take(): RealtimeCommand? {
        scheduled = false
        val seat = seat ?: return null
        unanswered++
        return if (fresh) RealtimeCommand.NewTable else RealtimeCommand.Sit(seat.table, seat.chair)
    }

    /** O servidor respondeu uma escolha (aceitou ou recusou): vale a última. */
    fun answered() {
        unanswered = maxOf(0, unanswered - 1)
        if (unanswered == 0 && !scheduled) seat = null
    }

    companion object {
        /** Intervalo entre envios: o servidor recusa mais de 10 em 5 s. */
        const val INTERVAL_MS = 500L
    }
}
