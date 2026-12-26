package com.jongseowon.frameeditor

import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.res.stringResource
import java.text.NumberFormat
import java.text.ParsePosition
import java.util.Locale

@Composable
internal fun PhotoDurationDialog(initial:Double,maximum:Double,onClose:()->Unit,onApply:(Double)->Boolean){
    val formatter=remember{NumberFormat.getNumberInstance(Locale.getDefault()).apply{isGroupingUsed=false;maximumFractionDigits=3}}
    var input by remember(initial){mutableStateOf(formatter.format(initial))}
    val trimmed=input.trim()
    val pos=ParsePosition(0)
    val parsed=formatter.parse(trimmed,pos)?.toDouble()?.takeIf{pos.index==trimmed.length}?:trimmed.toDoubleOrNull()
    val valid=parsed!=null&&parsed.isFinite()&&parsed>=.1&&parsed<=maximum
    AlertDialog(onDismissRequest=onClose,title={Text(stringResource(R.string.l10n_duration))},
        text={OutlinedTextField(input,{input=it.take(24)},singleLine=true,isError=!valid,supportingText={Text("0.1 – "+formatter.format(maximum.coerceAtLeast(0.0)))})},
        confirmButton={TextButton(enabled=valid,onClick={parsed?.let{onApply(it)}}){Text(stringResource(R.string.parity_apply))}},
        dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.l10n_cancel))}})
}
