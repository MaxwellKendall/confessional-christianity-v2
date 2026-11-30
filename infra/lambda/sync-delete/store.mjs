import { setTimeout as delay } from "node:timers/promises";

// BatchWriteItem takes at most 25 requests per call.
export const BATCH_LIMIT = 25;
const MAX_BATCH_ATTEMPTS = 8;

export function createDeleteStore(
  client,
  table,
  { GetCommand, QueryCommand, PutCommand, DeleteCommand, TransactWriteCommand, BatchWriteCommand },
  { sleep = delay } = {},
) {
  return {
    async get(pk, sk) {
      const result = await client.send(new GetCommand({
        TableName: table,
        Key: { pk, sk },
        ConsistentRead: true,
      }));
      return result.Item;
    },

    async queryPrefix(pk, prefix) {
      const items = [];
      let ExclusiveStartKey;
      do {
        const result = await client.send(new QueryCommand({
          TableName: table,
          KeyConditionExpression: "#pk = :pk AND begins_with(#sk, :prefix)",
          ExpressionAttributeNames: { "#pk": "pk", "#sk": "sk" },
          ExpressionAttributeValues: { ":pk": pk, ":prefix": prefix },
          ConsistentRead: true,
          ExclusiveStartKey,
        }));
        if (result.Items?.length) items.push(...result.Items);
        ExclusiveStartKey = result.LastEvaluatedKey;
      } while (ExclusiveStartKey);
      return items;
    },

    async putConditional(pk, sk, expected, value) {
      const condition = expected === undefined
        ? { ConditionExpression: "attribute_not_exists(#pk)", ExpressionAttributeNames: { "#pk": "pk" } }
        : {
            ConditionExpression: "#version = :version",
            ExpressionAttributeNames: { "#version": "version" },
            ExpressionAttributeValues: { ":version": expected },
          };
      try {
        await client.send(new PutCommand({
          TableName: table,
          Item: { pk, sk, ...value },
          ...condition,
        }));
        return true;
      } catch (error) {
        if (error.name === "ConditionalCheckFailedException") return false;
        throw error;
      }
    },

    async remove(pk, sk) {
      await client.send(new DeleteCommand({
        TableName: table,
        Key: { pk, sk },
      }));
    },

    // TKL-1091: deletes many items with BatchWriteItem (25 per call) instead of one DeleteItem each,
    // retrying UnprocessedItems with backoff, so large accounts fit inside the hook's timeout.
    // TKL-1134: `checkpoint` (the hook's deadline check) runs before every retry, so sustained throttling
    // stops the hook with SyncDeleteNotFinished instead of backing off past the Lambda timeout.
    async removeMany(keys, { checkpoint } = {}) {
      for (let start = 0; start < keys.length; start += BATCH_LIMIT) {
        let pending = keys.slice(start, start + BATCH_LIMIT).map(({ pk, sk }) => ({ DeleteRequest: { Key: { pk, sk } } }));
        for (let attempt = 0; pending.length; attempt++) {
          if (attempt >= MAX_BATCH_ATTEMPTS) {
            throw new Error(`Unprocessed deletes after ${MAX_BATCH_ATTEMPTS} attempts`);
          }
          if (attempt > 0) {
            checkpoint?.();
            await sleep(Math.min(25 * 2 ** attempt, 1000));
          }
          const result = await client.send(new BatchWriteCommand({ RequestItems: { [table]: pending } }));
          pending = result.UnprocessedItems?.[table] ?? [];
        }
      }
    },

    async commit(writes) {
      const TransactItems = writes.map(({ pk, sk, expected, value, del }) => {
        if (del) {
          return { Delete: { TableName: table, Key: { pk, sk } } };
        }
        const check = expected === undefined
          ? { ConditionExpression: "attribute_not_exists(#pk)", ExpressionAttributeNames: { "#pk": "pk" } }
          : {
              ConditionExpression: "#version = :version",
              ExpressionAttributeNames: { "#version": "version" },
              ExpressionAttributeValues: { ":version": expected },
            };
        const options = { TableName: table, ...check };
        return value
          ? { Put: { ...options, Item: { pk, sk, ...value } } }
          : { ConditionCheck: { ...options, Key: { pk, sk } } };
      });
      try {
        await client.send(new TransactWriteCommand({ TransactItems }));
        return true;
      } catch (error) {
        const codes = error.CancellationReasons?.map((reason) => reason.Code);
        if (
          error.name === "TransactionCanceledException" &&
          codes?.length &&
          codes.every((code) => ["None", "ConditionalCheckFailed", "TransactionConflict"].includes(code))
        ) {
          return false;
        }
        throw error;
      }
    },
  };
}
