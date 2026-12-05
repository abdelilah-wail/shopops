import json
import logging
import os
import uuid
from datetime import datetime, timezone

logger = logging.getLogger()
logger.setLevel(logging.INFO)


def _get_clients():
    import boto3

    return boto3.client("dynamodb"), boto3.client("s3")


def _parse_date_prefix(state_change_time: str) -> str:
    if state_change_time:
        try:
            normalized = state_change_time.replace("Z", "+00:00")
            # CloudWatch often formats offsets like +0000
            if len(normalized) >= 5 and normalized[-5] in ("+", "-") and ":" not in normalized[-5:]:
                normalized = f"{normalized[:-2]}:{normalized[-2:]}"
            dt = datetime.fromisoformat(normalized).astimezone(timezone.utc)
            return dt.strftime("%Y/%m/%d")
        except ValueError:
            pass
    return datetime.now(timezone.utc).strftime("%Y/%m/%d")


def _build_incident_record(sns_record: dict) -> dict:
    sns_payload = sns_record.get("Sns", {})
    raw_message = sns_payload.get("Message", "")
    try:
        alarm = json.loads(raw_message) if isinstance(raw_message, str) else dict(raw_message)
    except (TypeError, ValueError) as exc:
        raise ValueError("SNS Message is not valid CloudWatch alarm JSON") from exc

    alarm_name = alarm.get("AlarmName", "unknown-alarm")
    raw_state = alarm.get("NewStateValue", "UNKNOWN")
    state = "resolved" if raw_state == "OK" else raw_state
    reason = alarm.get("NewStateReason", "")
    timestamp = alarm.get("StateChangeTime") or sns_payload.get("Timestamp") or datetime.now(timezone.utc).isoformat()
    region = alarm.get("Region", os.environ.get("AWS_REGION", "us-east-1"))
    trigger = alarm.get("Trigger") or {}

    incident_id = str(uuid.uuid4())
    return {
        "id": incident_id,
        "alarm_name": alarm_name,
        "state": state,
        "raw_state": raw_state,
        "reason": reason,
        "timestamp": timestamp,
        "region": region,
        "source": "cloudwatch-sns",
        "trigger": {
            "metric_name": trigger.get("MetricName", ""),
            "namespace": trigger.get("Namespace", ""),
        },
    }


def lambda_handler(event, context):
    table_name = os.environ["INCIDENTS_TABLE"]
    bucket_name = os.environ["INCIDENTS_BUCKET"]

    records = event.get("Records") or []
    if not records:
        logger.warning("Received event with no SNS Records.")
        return {"processed": 0, "incident_ids": []}

    dynamodb, s3 = _get_clients()
    incident_ids = []

    for idx, record in enumerate(records):
        try:
            incident = _build_incident_record(record)
            incident_id = incident["id"]
            date_prefix = _parse_date_prefix(incident["timestamp"])
            s3_key = f"incidents/{date_prefix}/{incident_id}.json"

            logger.info(
                "Processing incident id=%s alarm=%s state=%s",
                incident_id,
                incident["alarm_name"],
                incident["state"],
            )

            dynamodb.put_item(
                TableName=table_name,
                Item={
                    "id": {"S": incident_id},
                    "alarm_name": {"S": incident["alarm_name"]},
                    "state": {"S": incident["state"]},
                    "reason": {"S": incident["reason"]},
                    "timestamp": {"S": incident["timestamp"]},
                    "source": {"S": incident["source"]},
                },
            )

            s3.put_object(
                Bucket=bucket_name,
                Key=s3_key,
                Body=json.dumps(incident, indent=2).encode("utf-8"),
                ContentType="application/json",
            )

            logger.info("Stored incident id=%s in DynamoDB and s3://%s/%s", incident_id, bucket_name, s3_key)
            incident_ids.append(incident_id)
        except Exception:
            logger.exception("Failed processing SNS record index=%d", idx)
            raise

    return {"processed": len(incident_ids), "incident_ids": incident_ids}
