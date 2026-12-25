import asyncio

import aioboto3
from botocore.exceptions import ClientError
from platform_core.config import S3Settings


async def main() -> None:
    settings = S3Settings()
    async with aioboto3.Session().client(
        "s3",
        endpoint_url=settings.endpoint_url,
        aws_access_key_id=settings.access_key,
        aws_secret_access_key=settings.secret_access_key.get_secret_value(),
        region_name=settings.region_name,
    ) as s3:
        try:
            await s3.head_bucket(Bucket=settings.bucket_name)
        except ClientError as error:
            if error.response["ResponseMetadata"]["HTTPStatusCode"] != 404:
                raise
            await s3.create_bucket(Bucket=settings.bucket_name)


asyncio.run(main())
