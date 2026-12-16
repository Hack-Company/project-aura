package com.hackcompany.aura_app

import androidx.core.content.FileProvider

/**
 * Aura's own provider for downloaded updates. A subclass, so it does not
 * clash with plugins that declare androidx's FileProvider themselves.
 */
class AuraFileProvider : FileProvider()
