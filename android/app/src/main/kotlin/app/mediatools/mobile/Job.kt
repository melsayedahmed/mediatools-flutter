package app.mediatools.mobile

/** One running task: carries its progress out and the wish to stop in. */
open class Job(val id: String, private val report: (Float) -> Unit) {
    @Volatile
    open var cancelled = false
    private var last = -1

    /** Throws when the user pressed cancel. Called often, from every loop. */
    fun check() {
        if (cancelled) throw Cancelled()
    }

    /** 0 to 1. Only whole percents are passed on. */
    open fun progress(value: Float) {
        val percent = (value.coerceIn(0f, 1f) * 100).toInt()
        if (percent > last) {
            last = percent
            report(percent / 100f)
        }
    }

    /** A stretch of this job, for work done in several steps. */
    fun part(from: Float, to: Float): Job {
        val whole = this
        return object : Job(id, {}) {
            override var cancelled: Boolean
                get() = whole.cancelled
                set(_) {}

            override fun progress(value: Float) = whole.progress(from + value.coerceIn(0f, 1f) * (to - from))
        }
    }
}

/** The values of a tool's form, already checked on the Dart side. */
class Options(private val values: Map<String, Any?>) {
    fun text(key: String): String = values[key]?.toString() ?: throw Fail("INVALID_OPTIONS", "missing $key")
    fun number(key: String): Double = (values[key] as? Number)?.toDouble() ?: values[key]?.toString()?.toDoubleOrNull() ?: throw Fail("INVALID_OPTIONS", "missing $key")
    fun on(key: String): Boolean = values[key] == true
}
