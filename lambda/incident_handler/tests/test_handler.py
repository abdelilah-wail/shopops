import copy
import json
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

HANDLER_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HANDLER_DIR))

import handler  # noqa: E402


class TestIncidentHandler(unittest.TestCase):
    def setUp(self):
        sample_path = Path(__file__).resolve().parent / "sample_alarm_event.json"
        self.sample_event = json.loads(sample_path.read_text(encoding="utf-8"))
        self.env_patch = patch.dict(
            os.environ,
            {
                "INCIDENTS_TABLE": "shopops-incidents",
                "INCIDENTS_BUCKET": "shopops-incidents-000000000000-us-east-1",
                "AWS_REGION": "us-east-1",
            },
        )
        self.env_patch.start()

    def tearDown(self):
        self.env_patch.stop()

    @patch("handler._get_clients")
    def test_alarm_event_writes_dynamodb_and_s3(self, mock_get_clients):
        mock_ddb = MagicMock()
        mock_s3 = MagicMock()
        mock_get_clients.return_value = (mock_ddb, mock_s3)

        result = handler.lambda_handler(self.sample_event, None)

        self.assertEqual(result["processed"], 1)
        self.assertEqual(len(result["incident_ids"]), 1)
        incident_id = result["incident_ids"][0]

        mock_ddb.put_item.assert_called_once()
        ddb_kwargs = mock_ddb.put_item.call_args.kwargs
        self.assertEqual(ddb_kwargs["TableName"], "shopops-incidents")
        item = ddb_kwargs["Item"]
        self.assertEqual(item["id"]["S"], incident_id)
        self.assertEqual(item["alarm_name"]["S"], "shopops-test-alarm")
        self.assertEqual(item["state"]["S"], "ALARM")
        self.assertEqual(item["source"]["S"], "cloudwatch-sns")
        self.assertEqual(item["timestamp"]["S"], "2026-12-05T08:00:00.000+0000")

        mock_s3.put_object.assert_called_once()
        s3_kwargs = mock_s3.put_object.call_args.kwargs
        self.assertEqual(s3_kwargs["Bucket"], "shopops-incidents-000000000000-us-east-1")
        self.assertEqual(s3_kwargs["Key"], f"incidents/2026/12/05/{incident_id}.json")
        self.assertEqual(s3_kwargs["ContentType"], "application/json")
        body = json.loads(s3_kwargs["Body"].decode("utf-8"))
        self.assertEqual(body["state"], "ALARM")
        self.assertEqual(body["alarm_name"], "shopops-test-alarm")

    @patch("handler._get_clients")
    def test_ok_event_records_resolved(self, mock_get_clients):
        mock_ddb = MagicMock()
        mock_s3 = MagicMock()
        mock_get_clients.return_value = (mock_ddb, mock_s3)

        ok_event = copy.deepcopy(self.sample_event)
        msg = json.loads(ok_event["Records"][0]["Sns"]["Message"])
        msg["NewStateValue"] = "OK"
        msg["NewStateReason"] = "Back to normal"
        ok_event["Records"][0]["Sns"]["Message"] = json.dumps(msg)

        result = handler.lambda_handler(ok_event, None)
        self.assertEqual(result["processed"], 1)
        item = mock_ddb.put_item.call_args.kwargs["Item"]
        self.assertEqual(item["state"]["S"], "resolved")
        body = json.loads(mock_s3.put_object.call_args.kwargs["Body"].decode("utf-8"))
        self.assertEqual(body["state"], "resolved")
        self.assertEqual(body["raw_state"], "OK")

    @patch("handler._get_clients")
    def test_dynamodb_error_propagates(self, mock_get_clients):
        mock_ddb = MagicMock()
        mock_s3 = MagicMock()
        mock_ddb.put_item.side_effect = RuntimeError("DynamoDB unavailable")
        mock_get_clients.return_value = (mock_ddb, mock_s3)

        with self.assertRaises(RuntimeError):
            handler.lambda_handler(self.sample_event, None)
        mock_s3.put_object.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
