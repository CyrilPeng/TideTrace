import json
from pathlib import Path

from jsonschema import Draft202012Validator, FormatChecker


root = Path(__file__).resolve().parents[1]
contract = root / 'contracts/v1'
schema = json.loads((contract / 'edition.schema.json').read_text(encoding='utf-8'))
sample = (contract / 'fixtures/edition.json').read_bytes()
Draft202012Validator.check_schema(schema)
Draft202012Validator(schema, format_checker=FormatChecker()).validate(json.loads(sample))
asset = root / 'apps/tidetrace/assets/sample/edition.json'
if asset.exists() and asset.read_bytes() != sample:
    raise SystemExit('The app sample differs from the contract fixture')
print('Public edition schema validated')
