package com.saathi.winter.saathi_mobile

internal data class WeatherHour(val time: Long, val feelsLike: Double, val code: Int, val wind: Double)

internal data class ForecastAdvisory(val flags: Int, val firstHour: Long, val lastHour: Long)

internal object ForecastAlertPolicy {
    const val COLD = 1
    const val FREEZING = 2
    const val SNOW = 4
    const val RAIN = 8
    const val STORM = 16
    const val WIND = 32
    private val knownCodes = setOf(0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65,
        66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99)

    fun assess(hours: List<WeatherHour>, nowSeconds: Long): ForecastAdvisory? {
        val start = nowSeconds - nowSeconds % 3600
        val window = hours.filter { it.time in start until start + 6 * 3600 }
        if (window.size != 6 || window.withIndex().any { (index, hour) ->
            hour.time != start + index * 3600 ||
                hour.feelsLike !in -100.0..75.0 || hour.wind !in 0.0..350.0 ||
                hour.code !in knownCodes
        }) return null
        var flags = 0
        for (hour in window) {
            if (hour.feelsLike <= 5) flags = flags or COLD
            if (hour.feelsLike <= 0) flags = flags or FREEZING
            if (hour.code in setOf(71, 73, 75, 77, 85, 86)) flags = flags or SNOW
            if (hour.code in setOf(65, 66, 67, 82)) flags = flags or RAIN
            if (hour.code in setOf(95, 96, 99)) flags = flags or STORM
            if (hour.wind >= 40) flags = flags or WIND
        }
        return ForecastAdvisory(flags, start, start + 6 * 3600)
    }

    fun novel(flags: Int, seen: Int): Int = flags and seen.inv()
}
