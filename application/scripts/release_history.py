"""One small Parameter Store document per environment. Never persist Compose or secret values."""
import json

from botocore.exceptions import ClientError


FIELDS = ("environment", "release", "deployment", "previous", "backend_image", "web_image",
          "compose_revision", "config_secret_id", "config_secret_version")


def record(deployment):
    return {key: deployment[key] for key in FIELDS} if deployment is not None else None


class ReleaseHistory:
    def __init__(self, ssm, prefix):
        self.ssm = ssm
        self.name = "/orderly/" + prefix.split("/", 1)[1] + "/deployments"

    def read(self):
        try:
            response = self.ssm.get_parameter(Name=self.name)
        except ClientError as exc:
            if exc.response["Error"]["Code"] == "ParameterNotFound":
                return None
            raise
        data = json.loads(response["Parameter"]["Value"])
        stable, previous = data["stable"], data["previous"]
        if (stable, previous) != (None, None) and (
            not stable or stable["previous"] != (previous["deployment"] if previous else None)
        ):
            raise RuntimeError("Inconsistent Parameter Store deployment history")
        return {"stable": record(stable), "previous": record(previous)}

    def promote(self, stable, previous, *, create):
        # GitHub serializes writers. Publish both pointers in one write after verification.
        data = {"stable": record(stable), "previous": record(previous)}
        value = json.dumps(data, separators=(",", ":"))
        if len(value.encode()) > 4096:
            raise RuntimeError("Deployment history exceeds the standard parameter size")
        self.ssm.put_parameter(Name=self.name, Type="String", Value=value, Tier="Standard",
                               Overwrite=not create)
