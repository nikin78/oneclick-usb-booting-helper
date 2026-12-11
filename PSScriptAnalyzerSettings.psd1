@{
    # Project-wide PSScriptAnalyzer settings for the PowerShell 5.1 build and test scripts.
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
