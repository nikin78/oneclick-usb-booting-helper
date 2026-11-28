@{
    # Project-wide PSScriptAnalyzer settings for OneClick_USB_Boot.bat (hybrid Batch + PowerShell 5.1 CLI).
    # Keep all bug, syntax, encoding, automatic-variable, unused-variable, and unused-parameter checks active.
    ExcludeRules = @(
        'PSAvoidUsingWriteHost',
        'PSAvoidUsingPositionalParameters',
        'PSUseShouldProcessForStateChangingFunctions',
        'PSAvoidUsingEmptyCatchBlock',
        'PSUseApprovedVerbs',
        'PSUseSingularNouns',
        'PSAvoidUsingInvokeExpression'
    )
}
