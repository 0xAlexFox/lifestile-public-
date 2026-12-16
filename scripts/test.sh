#!/bin/bash
set -euo pipefail

usage() {
    cat <<'EOF'
Использование: ./scripts/test.sh [all|unit|integration|component|ui]

По умолчанию: all, iPhone 18 Pro Max в Simulator.
TEST_DESTINATION — destination xcodebuild, например:
  TEST_DESTINATION='platform=iOS Simulator,id=<UDID>' ./scripts/test.sh
TEST_OUTPUT_ROOT — существующая папка для уникальных каталогов результатов
  (по умолчанию /private/tmp).

Каждый запуск сохраняет build.log и Tests.xcresult в новом каталоге.
EOF
}

if [[ $# -eq 1 && ( "$1" == '--help' || "$1" == '-h' ) ]]; then
    usage
    exit 0
fi
if [[ $# -gt 1 ]]; then
    usage >&2
    exit 2
fi

suite="${1:-all}"
filters=()
case "$suite" in
    all) ;;
    unit) filters=(-only-testing:LifestyleTests/BodyHistoryInteractionTests/testDoneAcceptsShownLBMButStillRejectsMissingSourceAndImpossibleMass -only-testing:LifestyleTests/BodyHistoryInteractionTests/testReorderingPreservesHiddenFieldsAndAppendsNewMetrics -only-testing:LifestyleTests/BodyMeasurementHistoryTests -only-testing:LifestyleTests/NutritionDomainTests -only-testing:LifestyleTests/NutritionEnergyMethodTests -only-testing:LifestyleTests/NutritionActiveEnergyTests -only-testing:LifestyleTests/NutritionCalorieBalanceTests
        -only-testing:LifestyleTests/NutritionActivityGoalTests/testP1UsesObservedEnergyOnlyAfterConfirmedDay
        -only-testing:LifestyleTests/NutritionActivityGoalTests/testMacroProjectionPreservesRulesAndFlagsExcessWithoutInventingRemainder) ;;
    integration) filters=(-only-testing:LifestyleTests/BodyHistoryInteractionTests/testDeleteUpdatesModelPurgesPDFAndAllowsReimportWithoutAffectingOtherRecords -only-testing:LifestyleTests/BodyHistoryInteractionTests/testFailedDeletionKeepsModelRecordAndOriginalPDF -only-testing:LifestyleTests/InBodyPDFParserTests -only-testing:LifestyleTests/BodyMeasurementStoreTests -only-testing:LifestyleTests/AppDataIntegrationTests -only-testing:LifestyleTests/NutritionEnergyPersistenceTests
        -only-testing:LifestyleTests/NutritionActivityGoalTests/testConfirmedDaySurvivesPolicyChangesAndArchiveRoundTrip) ;;
    component) filters=(-only-testing:LifestyleTests/BodyMeasurementReviewTests -only-testing:LifestyleTests/NutritionEditorTests -only-testing:LifestyleTests/NutritionEnergyEditorTests) ;;
    ui) filters=(-only-testing:LifestyleUITests) ;;
    *) usage >&2; exit 2 ;;
esac

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="${TEST_DESTINATION:-platform=iOS Simulator,name=iPhone 18 Pro Max}"
# Keep this command isolated from physical devices and their application data.
if [[ "$destination" != 'platform=iOS Simulator,'* ]]; then
    echo 'TEST_DESTINATION должен указывать на iOS Simulator.' >&2
    exit 2
fi
command -v xcodebuild >/dev/null
result_directory="$(mktemp -d "${TEST_OUTPUT_ROOT:-/private/tmp}/lifestyle-tests.XXXXXX")"
echo "Набор: $suite"
echo "Результаты: $result_directory"
echo "Назначение: $destination"

arguments=(-project "$project_root/Lifestyle.xcodeproj" -scheme Lifestyle -configuration Debug
    -destination "$destination" -derivedDataPath "$result_directory/DerivedData"
    -resultBundlePath "$result_directory/Tests.xcresult"
    -parallel-testing-enabled NO -jobs 2 CODE_SIGNING_ALLOWED=NO)
# Bash 3.2 (included with macOS) treats empty arrays as unset with nounset enabled.
if [[ ${#filters[@]} -gt 0 ]]; then
    arguments+=("${filters[@]}")
fi
set +e
xcodebuild "${arguments[@]}" test 2>&1 | tee "$result_directory/build.log"
pipeline_status=("${PIPESTATUS[@]}")
test_status=${pipeline_status[0]}
if [[ "$test_status" -eq 0 && "${pipeline_status[1]}" -ne 0 ]]; then
    test_status=${pipeline_status[1]}
fi
set -e
echo "Код завершения xcodebuild: $test_status"
exit "$test_status"
