# Works around a native crash in JIT-compiled OkHttp hostname parsing by keeping the IDN table out of that method.
-keep,allowobfuscation class okhttp3.internal.idn.** { <fields>; <methods>; }
# kotlin-logging's JVM artifact (:local) carries an adapter for logback, which the app does not ship.
-dontwarn ch.qos.logback.classic.Level
-dontwarn ch.qos.logback.classic.Logger
-dontwarn ch.qos.logback.classic.LoggerContext
-dontwarn ch.qos.logback.classic.spi.ILoggingEvent
# LiveKit's own speaker switch is left out (:feature:voice): the app hands it NoAudioHandler.
-dontwarn com.twilio.audioswitch.**
