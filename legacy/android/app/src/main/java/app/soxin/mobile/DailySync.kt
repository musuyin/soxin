package app.soxin.mobile

import android.content.Context
import androidx.work.*
import java.util.concurrent.TimeUnit

class DailySync(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val prefs = applicationContext.getSharedPreferences("sync", Context.MODE_PRIVATE)
        prefs.edit().putLong("attempt", System.currentTimeMillis()).apply()
        return try {
            val result = Termux.run(applicationContext, Operation.SYNC)
            when {
                result.code == 0 -> {
                    if (result.status == "Synchronized") prefs.edit().putLong("success",System.currentTimeMillis()).apply()
                    Result.success()
                }
                result.code == 2 -> Result.success()
                else -> Result.retry()
            }
        } catch (e: IllegalStateException) {
            prefs.edit().putBoolean("deferred", true).apply()
            Result.success()
        } catch (e: SecurityException) {
            prefs.edit().putBoolean("deferred", true).apply()
            Result.success()
        } catch (e: Exception) { Result.retry() }
    }
    companion object {
        fun schedule(c: Context) {
            val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
            val work = PeriodicWorkRequestBuilder<DailySync>(1,TimeUnit.DAYS)
                .setInitialDelay(1,TimeUnit.DAYS).setConstraints(constraints)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.MINUTES).build()
            WorkManager.getInstance(c).enqueueUniquePeriodicWork("memory-daily",ExistingPeriodicWorkPolicy.KEEP,work)
            val prefs = c.getSharedPreferences("sync", Context.MODE_PRIVATE)
            if (!prefs.getBoolean("deferred",false) && System.currentTimeMillis() - prefs.getLong("attempt",0L) >= TimeUnit.DAYS.toMillis(1)) {
                WorkManager.getInstance(c).enqueueUniqueWork("memory-catchup",ExistingWorkPolicy.KEEP,
                    OneTimeWorkRequestBuilder<DailySync>().setConstraints(constraints).build())
            }
        }
    }
}
