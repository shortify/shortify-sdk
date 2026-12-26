package com.shortify.sdk

private val playId = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}", RegexOption.IGNORE_CASE)

internal fun playAttributionId(id: String?): Attribution? =
    if (id != null && playId.matches(id)) Attribution(attributionId = id) else null
