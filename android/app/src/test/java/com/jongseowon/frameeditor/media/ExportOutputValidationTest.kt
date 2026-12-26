package com.jongseowon.frameeditor.media

import org.junit.Assert.*
import org.junit.Test

class ExportOutputValidationTest {
    @Test fun acceptsNormalQuantizationAndVariableCadence() {
        assertTrue(ExportOutputValidation.matches(2.0, 1967, 59, 30))
        assertTrue(ExportOutputValidation.matches(2.0, 2000, 24, 30))
        assertTrue(ExportOutputValidation.matches(.1, 100, 3, 30))
        assertTrue(ExportOutputValidation.matches(1800.0, 1800900, 54000, 30))
    }

    @Test fun rejectsMissingDurationAndMaterialTruncation() {
        assertFalse(ExportOutputValidation.matches(1.0, 100, 3, 30))
        assertFalse(ExportOutputValidation.matches(.2, 40, 1, 30))
        assertFalse(ExportOutputValidation.matches(1800.0, 1790000, 53700, 30))
        assertFalse(ExportOutputValidation.matches(2.0, null, 60, 30))
        assertFalse(ExportOutputValidation.matches(2.0, 2000, 0, 30))
        assertFalse(ExportOutputValidation.matches(2.0, 2000, 120, 30))
        assertFalse(ExportOutputValidation.matches(Double.NaN, 2000, 60, 30))
    }

    @Test fun diskEstimateDoesNotWrapAround() {
        val reserve = 128L * 1024 * 1024
        assertTrue(ExportOutputValidation.hasSpace(1.0, 2, reserve + 282000, reserve))
        assertFalse(ExportOutputValidation.hasSpace(1.0, 2, reserve + 281999, reserve))
        assertFalse(ExportOutputValidation.hasSpace(Double.MAX_VALUE, 200, Long.MAX_VALUE, reserve))
        assertFalse(ExportOutputValidation.hasSpace(1.0, 2, reserve - 1, reserve))
        assertFalse(ExportOutputValidation.hasSpace(Double.NaN, 2, Long.MAX_VALUE, reserve))
    }
}
